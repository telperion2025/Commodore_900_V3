{$mode objfpc}{$H+}{$B+}
unit test_hires;

{ Suite for the standalone C900P.HiRes unit (P7 pulled forward; spec:
  C900P.HiRes implementation spec). Synthetic checks run everywhere;
  the real-ROM chargen check skips cleanly without assets/roms. }

interface

function RunHires: Integer;

implementation

uses
  Classes, SysUtils, Types, C900P.Cpu.K, C900P.Loader, C900P.HiRes,
  z8001_kit;

const
  TEST_ROM_SIZE = $8000;  { size of the boot ROM image }
  PLANT_BASE    = $100000;  { where the tests put the fake kernel font }
  TEST_MEM_SIZE = $200000;  { size of the fake RAM }

var
  Con: THiResConsole;   { global: the record carries the 100 KB VRAM }

{ A ROM image with nothing but a font: every printable character gets a
  glyph that is different from all others. }
procedure BuildSyntheticRom(var Rom: array of Byte);
var
  Code, I: Integer;
  Base: LongWord;
begin
  FillChar(Rom[0], Length(Rom), 0);
  for Code := $20 to $7E do
  begin
    Base := CHARGEN + LongWord(Code) * GLYPH_BYTES;
    Rom[Base + 8] := Code;
    Rom[Base + 9] := $10;   { header word 4 = (code << 8) | $0010 }
    for I := 0 to TPL_ROWS - 1 do
    begin
      Rom[Base + 2 * (TPL_FIRST + I)] := (Code + I) and $FF;
      Rom[Base + 2 * (TPL_FIRST + I) + 1] := (Code * 3 + I) and $FF;
    end;
  end;
end;

{ A RAM image that contains a kernel font at Base. The rest is FF, which
  can never look like a font, so the scan has exactly one place to find. }
procedure BuildFontMem(var Mem: array of Byte; Base: LongInt);
var
  Code, R: Integer;
  E: LongInt;
  W: Word;
begin
  FillChar(Mem[0], Length(Mem), $FF);
  for Code := 0 to KFONT_CODES - 1 do
  begin
    E := Base + Code * KFONT_ENTRY;
    for R := 0 to KCELL_H - 1 do
    begin
      if Code = $20 then
        W := 0   { space entry: 50 zero bytes }
      else if (Code >= 46) and (R >= KGLYPH_ROWS) then
        W := 0   { printable tail rows 20..24 must be zero }
      else
        W := (Word(Code) shl 8) or Word(R);
      Mem[E + 2 * R] := W shr 8;
      Mem[E + 2 * R + 1] := W and $FF;
    end;
  end;
end;

{ Draws one letter as the kernel does. Its cells are 12 pixels wide and do
  not start at byte boundaries, so this works pixel by pixel. The kernel
  shows ink as 0 bits. }
procedure StampKernelGlyph(Row, Col: Byte; Code: Byte);
var
  RI, I: LongWord;
  Px0, Sl, P, V, Bit: LongWord;
begin
  for RI := 0 to KGLYPH_ROWS - 1 do
  begin
    V := Con.KernelTemplates[Code][RI];
    Px0 := Col * KCELL_W;
    Sl := (Row * KCELL_H + KGLYPH_TOP + RI) * SCANLINE;
    for I := 0 to KCELL_W - 1 do
    begin
      P := Px0 + I;
      Bit := (V shr (KCELL_W - 1 - I)) and 1;   { 1 = ink }
      if Bit = 1 then
        Con.VRAM[Sl + P div 8] := Con.VRAM[Sl + P div 8] and
          not (Byte(1 shl (7 - P mod 8)))
      else
        Con.VRAM[Sl + P div 8] := Con.VRAM[Sl + P div 8] or
          Byte(1 shl (7 - P mod 8));
    end;
  end;
end;

{ Loads the font from the fake ROM, then checks that a short image and a
  damaged record are refused. }
procedure TestChargenLoad;
var
  Rom: array[0..TEST_ROM_SIZE - 1] of Byte;
  Bad: array[0..TEST_ROM_SIZE - 1] of Byte;
  Raised: Boolean;
begin
  BuildSyntheticRom(Rom);
  HiResInit(Con);
  HiResLoadChargen(Con, Rom);
  Check('chargen loaded from synthetic image', Con.HasRom, '');
  Check('template for $41 extracted',
    (Con.Templates[$41][0] = (($41 + 0) shl 8) or ($41 * 3 + 0)) and
    (Con.TemplateValid[$41]), '');
  Raised := False;
  try
    HiResLoadChargen(Con, Rom[0..100]);
  except
    on EHiRes do
      Raised := True;
  end;
  Check('short image raises EHiRes', Raised, '');
  Bad := Rom;
  Bad[CHARGEN + $41 * GLYPH_BYTES + 9] := $99;   { corrupt header }
  Raised := False;
  try
    HiResLoadChargen(Con, Bad);
  except
    on EHiRes do
      Raised := True;
  end;
  Check('bad record header raises EHiRes', Raised, '');
end;

{ Text size in the ROM's font. }
procedure TestGeometry;
var
  P: TPoint;
begin
  P := HiResScreenGeometry(Con);
  Check('screen geometry 64x24', (P.X = 64) and (P.Y = 24),
    IntToStr(P.X) + 'x' + IntToStr(P.Y));
end;

{ Draw, read back, and damage one cell. }
procedure TestStampDecode;
var
  Rom: array[0..TEST_ROM_SIZE - 1] of Byte;
  S: TScreen;
begin
  BuildSyntheticRom(Rom);
  HiResInit(Con);
  HiResLoadChargen(Con, Rom);
  HiResStamp(Con, 0, 0, Ord('H'));
  HiResStamp(Con, 0, 1, Ord('i'));
  HiResStamp(Con, 0, 2, Ord('!'));
  S := HiResText(Con);
  Check('stamp+decode round-trip row 0', (Length(S) = 24) and
    (Copy(S[0], 1, 3) = 'Hi!'), Copy(S[0], 1, 8));
  Check('blank cell decodes as space', S[0][5] = ' ', S[0][5]);
  Con.VRAM[ROW_BASE + 3 * 2] := $FF;   { corrupt cell (0,3) }
  S := HiResText(Con);
  Check('unmatched non-empty cell decodes as ?', S[0][4] = '?', S[0][4]);
end;

{ The kernel's font is found by its shape, because its address differs
  between kernels. Each case breaks one of the rules that the scan uses. }
procedure TestKernelFontScan;
var
  Mem: array[0..TEST_MEM_SIZE - 1] of Byte;
  Base: LongInt;
begin
  BuildFontMem(Mem, PLANT_BASE);
  HiResInit(Con);
  Base := HiResLoadKernelFont(Con, Mem, 0);   { wrong hint on purpose }
  Check('font found at non-hint address by scan', Base = PLANT_BASE,
    IntToHex(Base, 6));
  Check('kernel font marked loaded', Con.HasKernelFont, '');
  Check('hint tried first', HiResLoadKernelFont(Con, Mem, PLANT_BASE) =
    PLANT_BASE, '');
  FillChar(Mem[0], Length(Mem), $FF);
  Check('all-FF RAM: not found returns -1',
    HiResLoadKernelFont(Con, Mem, 0) = -1, '');
  BuildFontMem(Mem, PLANT_BASE);
  Mem[PLANT_BASE + $20 * KFONT_ENTRY] := 1;    { space entry nonzero }
  Check('space entry nonzero rejected',
    HiResLoadKernelFont(Con, Mem, 0) = -1, '');
  BuildFontMem(Mem, PLANT_BASE);
  FillChar(Mem[PLANT_BASE + 108 * KFONT_ENTRY], KFONT_ENTRY, 0);  { 'l' blank }
  Check('blank l entry rejected', HiResLoadKernelFont(Con, Mem, 0) = -1, '');
  BuildFontMem(Mem, PLANT_BASE);
  Mem[PLANT_BASE + 65 * KFONT_ENTRY + 40] := 1;  { tail row nonzero }
  Check('nonzero tail rows rejected',
    HiResLoadKernelFont(Con, Mem, 0) = -1, '');
end;

{ Reads a screen in the kernel's font: 85 columns by 32 rows. }
procedure TestKernelDecode;
var
  Mem: array[0..TEST_MEM_SIZE - 1] of Byte;
  S: TScreen;
begin
  BuildFontMem(Mem, PLANT_BASE);
  HiResInit(Con);
  HiResLoadKernelFont(Con, Mem, PLANT_BASE);
  FillChar(Con.VRAM, SizeOf(Con.VRAM), 0);     { blank background }
  StampKernelGlyph(0, 0, Ord('A'));
  StampKernelGlyph(0, 1, Ord('b'));
  S := HiResKernelText(Con);
  Check('kernel decode 85x32', (Length(S) = 32) and (Length(S[0]) = 85),
    IntToStr(Length(S)) + 'x' + IntToStr(Length(S[0])));
  Check('kernel glyphs decode (inverted polarity)',
    (S[0][1] = 'A') and (S[0][2] = 'b'), Copy(S[0], 1, 4));
  Check('blank cell decodes as space', S[0][3] = ' ', S[0][3]);
  FillChar(Con.VRAM, SizeOf(Con.VRAM), $AA);    { unmatched pattern }
  S := HiResKernelText(Con);
  Check('unmatched non-blank cell decodes as ?', S[0][1] = '?', S[0][1]);
end;

{ The two ways to get the picture out: raw bytes, and a PBM file with a
  12-byte header. }
procedure TestRender;
var
  Rom: array[0..TEST_ROM_SIZE - 1] of Byte;
  Buf: array[0..VRAM_SIZE - 1] of Byte;
  Fs: TFileStream;
  Header: AnsiString;
  N: Int64;
  BodyOk: Boolean;
  I: LongWord;
begin
  BuildSyntheticRom(Rom);
  HiResInit(Con);
  HiResLoadChargen(Con, Rom);
  HiResStamp(Con, 2, 3, Ord('X'));
  HiResRenderBytes(Con, Buf[0]);
  BodyOk := True;
  for I := 0 to VRAM_SIZE - 1 do
    if Buf[I] <> Con.VRAM[I] then
      BodyOk := False;
  Check('HiResRenderBytes returns VRAM unchanged', BodyOk, '');
  HiResRenderPBM(Con, 'test_hires_tmp.pbm');
  Fs := TFileStream.Create('test_hires_tmp.pbm', fmOpenRead);
  try
    N := Fs.Size;
    SetLength(Header, 12);
    Fs.ReadBuffer(Header[1], 12);
    Check('PBM header is P4 1024 800',
      Header = 'P4' + #10 + '1024 800' + #10, Header);
    Check('PBM size = header + 102400', N = 12 + VRAM_SIZE, IntToStr(N));
    Fs.Position := 12;
    FillChar(Buf[0], VRAM_SIZE, 0);
    Fs.ReadBuffer(Buf[0], VRAM_SIZE);
    BodyOk := True;
    for I := 0 to VRAM_SIZE - 1 do
      if Buf[I] <> Con.VRAM[I] then
        BodyOk := False;
    Check('PBM body byte-identical to VRAM', BodyOk, '');
  finally
    Fs.Free;
  end;
  DeleteFile('test_hires_tmp.pbm');
end;

{ The same round trip with the font of the real boot ROM. }
procedure TestRealRomChargen;
var
  Img: TByteDyn;
  S: TScreen;
begin
  if not HaveRoms then
  begin
    Skip('boot-ROM chargen round-trip');
    Exit;
  end;
  if not InterleaveBootRoms(RomLoPath, RomHiPath, Img) then
  begin
    Skip('boot-ROM chargen round-trip');
    Exit;
  end;
  HiResInit(Con);
  HiResLoadChargen(Con, Img);
  HiResStamp(Con, 0, 0, Ord('C'));
  HiResStamp(Con, 0, 1, Ord('9'));
  HiResStamp(Con, 0, 2, Ord('0'));
  HiResStamp(Con, 0, 3, Ord('0'));
  S := HiResText(Con);
  Check('boot-ROM chargen round-trip decodes C900',
    Copy(S[0], 1, 4) = 'C900', Copy(S[0], 1, 8));
end;

function RunHires: Integer;
begin
  ResetCounts;
  TestChargenLoad;
  TestGeometry;
  TestStampDecode;
  TestKernelFontScan;
  TestKernelDecode;
  TestRender;
  TestRealRomChargen;
  Result := Summary('hires');
end;

end.

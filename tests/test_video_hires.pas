{$mode objfpc}{$H+}{$B+}
unit test_video_hires;

{ Hi-res bitmap card suite (ports tests/test_video_hires.py): pinned
  card constants, screen geometry, VRAM window through device-memory
  regions, template-match renderer with synthetic chargen, boot-ROM
  chargen extraction, and the hires boot gate. 32 checks + 2 ROM-gated
  skips fresh-clone. With the Commodore EPROMs the chargen pins (0x45FE,
  'a' dump words) run; with the synthetic ROM in the slots its own font
  is found by tag scan and the dump pin skips.
}

interface

function RunVideoHires: Integer;

implementation

uses
  SysUtils, C900P.Cpu.K, C900P.Cpu, C900P.Bus, C900P.Board, C900P.Loader,
  C900P.Machine, C900P.Video.Hires, z8001_kit;

{ A console with an invented font of two glyphs: "#" is solid and "|" is
  half a cell. Rev is the list that the decoder searches from picture to
  character code. }
procedure MakeSynthetic(var V: THiResConsole);
var
  I: Integer;
begin
  V := THiResConsole.Create;
  for I := 0 to ROW_SCANLINES - 1 do
  begin
    V.Templates[Ord('#')][I] := $FFFF;
    V.Templates[Ord('|')][I] := $FF00;
  end;
  V.TemplateValid[Ord('#')] := True;
  V.TemplateValid[Ord('|')] := True;
  SetLength(V.Rev, 2);
  V.Rev[0].Code := Ord('#');
  V.Rev[0].Words := V.Templates[Ord('#')];
  V.Rev[1].Code := Ord('|');
  V.Rev[1].Words := V.Templates[Ord('|')];
end;

{ Number of lines in a text: line feeds plus one. }
function CountLines(const S: string): Integer;
var
  I: Integer;
begin
  Result := 1;
  for I := 1 to Length(S) do
    if S[I] = #10 then
      Inc(Result);
end;

{ Line N (from 0) of a text. }
function LineN(const S: string; N: Integer): string;
var
  I, Cur, Start, Len: Integer;
begin
  Cur := -1;
  Start := 1;
  Len := 0;
  for I := 1 to Length(S) + 1 do
  begin
    if (I > Length(S)) or (S[I] = #10) then
    begin
      Inc(Cur);
      if Cur = N then
      begin
        Result := Copy(S, Start, Len);
        Exit;
      end;
      Start := I + 1;
      Len := 0;
    end
    else
      Inc(Len);
  end;
  Result := '';
end;

{ The layout of the bitmap as the boot ROM uses it, and as the tests below
  assume it. }
procedure TestConstants;
var
  Fit24: Boolean;
begin
  Check('VRAM window at physical 0x3E0000', HIRES_VRAM_BASE = $3E0000,
    IntToHex(HIRES_VRAM_BASE, 6));
  Check('VRAM size 0x19000 (1024x800 1bpp)', HIRES_VRAM_SIZE = $19000,
    IntToHex(HIRES_VRAM_SIZE, 6));
  Check('scanline 128 bytes (1024 px)', SCANLINE = $80,
    IntToHex(SCANLINE, 2));
  Check('text row 0 at window offset 0x1200', ROW_BASE = $1200,
    IntToHex(ROW_BASE, 4));
  Check('row pitch 0x1000 (32 scanlines)', ROW_PITCH = $1000,
    IntToHex(ROW_PITCH, 4));
  Check('glyph box height 22 scanlines', ROW_SCANLINES = 22,
    IntToStr(ROW_SCANLINES));
  Check('64 columns of 2-byte cells', HCOLS = 64, IntToStr(HCOLS));
  Check('chargen base in the ROM image', CHARGEN = $45FE,
    IntToHex(CHARGEN, 4));
  Check('chargen record 66 bytes', GLYPH_BYTES = 66, IntToStr(GLYPH_BYTES));
  Check('64 cells tile the scanline', HCOLS * 2 = SCANLINE, '');
  { 24 rows must fit, and a 25th must not. }
  Fit24 := (ROW_BASE + 23 * ROW_PITCH + ROW_SCANLINES * SCANLINE
            <= HIRES_VRAM_SIZE) and
           (HIRES_VRAM_SIZE <
            ROW_BASE + 24 * ROW_PITCH + ROW_SCANLINES * SCANLINE);
  Check('24 rows fit the window', Fit24, '');
end;

{ Text size in the ROM's font. }
procedure TestGeometry;
var
  V: THiResConsole;
  Cols, Rows: LongWord;
begin
  MakeSynthetic(V);
  V.ScreenGeometry(Cols, Rows);
  Check('geometry is 64x24', (Cols = 64) and (Rows = 24),
    IntToStr(Cols) + 'x' + IntToStr(Rows));
  V.Free;
end;

{ The bitmap is device memory that the CPU sees at 3E0000. }
procedure TestVramWindow;
var
  C: TCore;
  B: TBoard;
  V: THiResConsole;
begin
  C := TCore.Create;
  B := TBoard.Create(C, TBus.Create);
  V := THiResConsole.Create;
  B.AttachMemory(HIRES_VRAM_BASE, HIRES_VRAM_BASE + HIRES_VRAM_SIZE,
    V.Vram, HIRES_VRAM_SIZE);
  Check('bitmap absent before probe covers',
    not B.Mem.Populated(HIRES_VRAM_BASE - 1), '');
  Check('bitmap populated', B.Mem.Populated(HIRES_VRAM_BASE), '');
  Check('bitmap end populated',
    B.Mem.Populated(HIRES_VRAM_BASE + HIRES_VRAM_SIZE - 1), '');
  Check('past bitmap not populated',
    not B.Mem.Populated(HIRES_VRAM_BASE + HIRES_VRAM_SIZE), '');
  B.Mem.WriteB(HIRES_VRAM_BASE + $1200, $FF);
  B.Mem.WriteB(HIRES_VRAM_BASE + $1201, $FF);
  Check('CPU write lands in the bitmap',
    (V.Vram^[$1200] = $FF) and (V.Vram^[$1201] = $FF), '');
  V.Vram^[$1200] := 0;
  Check('bitmap write visible to CPU',
    B.Mem.ReadB(HIRES_VRAM_BASE + $1200) = 0, '');
  V.Vram^[5] := $5A;
  B.Reset;
  Check('reset() does not clear device VRAM', V.Vram^[5] = $5A,
    Hex8(V.Vram^[5]));
  C.Free;
end;

{ True when a glyph has no pixels at all. }
function TemplateBlank(const W: TGlyphWords): Boolean;
var
  I: Integer;
begin
  Result := True;
  for I := 0 to TPL_ROWS - 1 do
    if W[I] <> 0 then
      Result := False;
end;

{ True when no two glyphs look the same. Otherwise the screen could not be
  read back reliably. }
function TemplatesDistinct(V: THiResConsole): Boolean;
var
  A, B, I: Integer;
  Same: Boolean;
begin
  Result := True;
  for A := $20 to $7D do
    for B := A + 1 to $7E do
    begin
      Same := True;
      for I := 0 to TPL_ROWS - 1 do
        if V.Templates[A][I] <> V.Templates[B][I] then
          Same := False;
      if Same then
        Result := False;
    end;
end;

{ Takes the font out of the boot ROM. }
procedure TestChargen;
var
  Img, Bad, Short: TByteDyn;
  V: THiResConsole;
  Code, NValid, I: Integer;
  Raised: Boolean;
  AOk: Boolean;
  Want: array[0..11] of Word;
begin
  if not HaveRoms then
  begin
    Skip('chargen extraction');
    Exit;
  end;
  if not InterleaveBootRoms(RomLoPath, RomHiPath, Img) then
  begin
    Skip('chargen extraction');
    Exit;
  end;
  V := THiResConsole.Create;
  V.LoadChargen(Img);
  NValid := 0;
  for Code := $20 to $7E do
    if V.TemplateValid[Code] then
      Inc(NValid);
  Check('95 printable templates extracted', NValid = 95, IntToStr(NValid));
  Check('space template extracted', V.TemplateValid[$20], '');
  Check('template for ''A'' extracted', V.TemplateValid[Ord('A')], '');
  if HaveRealRoms then
  begin
    { Commodore EPROM pins: chargen at 0x45FE, 'a' as in the dump }
    Check('EPROM chargen found at 0x45FE', V.ChargenBase = CHARGEN,
      IntToHex(V.ChargenBase, 4));
    { The pixels of the letter "a" in the real ROM, one word for each scan
      line. Every line of the letter occurs twice. }
    Want[0] := $0FF0; Want[1] := $0FF0; Want[2] := $003C; Want[3] := $003C;
    Want[4] := $0FFC; Want[5] := $0FFC; Want[6] := $3C3C; Want[7] := $3C3C;
    Want[8] := $3C3C; Want[9] := $3C3C; Want[10] := $0FCF; Want[11] := $0FCF;
    AOk := True;
    for I := 0 to 11 do
      if V.Templates[Ord('a')][6 + I] <> Want[I] then
        AOk := False;
    Check('''a'' pixel words 15..26 match the dump', AOk, '');
  end
  else
  begin
    { any other boot image (the synthetic ROM's own font): the records
      are found by their tags, away from the EPROM offset }
    Check('own glyph records found by tag scan',
      (V.ChargenBase <> $FFFFFFFF) and (V.ChargenBase <> CHARGEN),
      IntToHex(V.ChargenBase, 8));
    Skip('''a'' pixel words (Commodore chargen dump pin)');
  end;
  Check('space template is blank', TemplateBlank(V.Templates[$20]), '');
  Check('95 templates pairwise distinct (decodable)',
    TemplatesDistinct(V), '');
  { Damage the header of one glyph record: the loader must refuse the
    image. }
  SetLength(Bad, Length(Img));
  for I := 0 to High(Img) do
    Bad[I] := Img[I];
  Bad[V.ChargenBase + $20 * GLYPH_BYTES + 8] :=
    Bad[V.ChargenBase + $20 * GLYPH_BYTES + 8] xor $FF;
  Raised := False;
  try
    V.LoadChargen(Bad);
  except
    on E: EMachineError do
      Raised := True;
  end;
  Check('corrupt chargen header rejected', Raised, '');
  SetLength(Short, $4000);
  for I := 0 to $3FFF do
    Short[I] := Img[I];
  Raised := False;
  try
    V.LoadChargen(Short);
  except
    on E: EMachineError do
      Raised := True;
  end;
  Check('short image rejected', Raised, '');
  V.Free;
end;

{ Draws glyphs into an empty bitmap and reads them back as text. }
procedure TestRenderer;
var
  V, V2: THiResConsole;
  Lines, L0, L1, L23, L2: string;
  W: TGlyphWords;
  AllWide: Boolean;
  I, LineLen, P: Integer;
  Same: Boolean;
begin
  MakeSynthetic(V);
  Lines := V.Text;
  Check('renderer returns 24 rows', CountLines(Lines) = 24,
    IntToStr(CountLines(Lines)));
  AllWide := True;
  LineLen := 0;
  for I := 1 to Length(Lines) + 1 do
  begin
    if (I > Length(Lines)) or (Lines[I] = #10) then
    begin
      if LineLen <> HCOLS then
        AllWide := False;
      LineLen := 0;
    end
    else
      Inc(LineLen);
  end;
  Check('renderer rows are 64 wide', AllWide, '');
  Check('empty bitmap renders blank',
    LineN(Lines, 0) = StringOfChar(' ', HCOLS), '');
  V.Stamp(0, 0, Ord('#'));
  V.Stamp(1, 3, Ord('|'));
  V.Stamp(23, 63, Ord('#'));
  Lines := V.Text;
  L0 := LineN(Lines, 0);
  L1 := LineN(Lines, 1);
  L23 := LineN(Lines, 23);
  Check('stamped glyph decodes by template match', L0[1] = '#', L0);
  Check('glyph at row 1 col 3 decodes', L1[4] = '|', L1);
  Check('last cell (row 23 col 63) decodes', L23[64] = '#', L23);
  { Turn all 16 pixels of each row of a cell round: inverse video. }
  V.Stamp(1, 7, Ord('|'));
  for I := 0 to ROW_SCANLINES - 1 do
  begin
    P := ROW_BASE + ROW_PITCH + 7 * 2 + I * SCANLINE;
    V.Vram^[P] := not V.Vram^[P];
    V.Vram^[P + 1] := not V.Vram^[P + 1];
  end;
  L1 := LineN(V.Text, 1);
  Check('inverse-video cell decodes', L1[8] = '|', L1);
  Check('other cells stay blank', L0[2] = ' ', L0);
  Check('joined text carries the row', Pos('#', V.TextJoined) > 0, '');
  V.Vram^[ROW_BASE + 2 * ROW_PITCH + 0] := $12;  { a byte that belongs to no glyph }
  L2 := LineN(V.Text, 2);
  Check('unmatched cell decodes to ?', L2[1] = '?', L2);
  V.Free;
  MakeSynthetic(V2);
  V2.Stamp(0, 5, Ord('|'));
  V2.CellWords(0, 5, W);
  Same := True;
  for I := 0 to ROW_SCANLINES - 1 do
    if W[I] <> V2.Templates[Ord('|')][I] then
      Same := False;
  Check('cell_words returns the stamped template', Same, '');
  V2.Free;
end;

{ Boots the ROM on the hi-res machine and reads its messages from the
  bitmap. }
procedure TestHiresGate;
var
  C: TCore;
  B: TBoard;
  V: THiResConsole;
  Steps: LongWord;
  Text: string;
  NValid, Code: Integer;
  NLines, I: Integer;
begin
  if not HaveRoms then
  begin
    Skip('hires boot gate');
    Exit;
  end;
  MakeMachine('hires', C, B, ImageHiRes, '', RomLoPath, RomHiPath, 1024);
  Check('board.video is the hi-res console', B.Video <> nil, '');
  V := THiResConsole(B.Video);
  NValid := 0;
  for Code := $20 to $7E do
    if V.TemplateValid[Code] then
      Inc(NValid);
  Check('hires console has chargen templates', NValid = 95, IntToStr(NValid));
  Text := '';
  for Steps := 1 to 9000000 do
  begin
    B.Step;
    if (Steps mod 100000 = 0) then
    begin
      Text := V.TextJoined;
      if Pos('Automatic boot in progress', Text) > 0 then
        Break;
    end;
  end;
  Check('boot reaches the automatic-boot line',
    Pos('Automatic boot in progress', Text) > 0,
    'steps=' + IntToStr(Steps) + ' pc=' + IntToHex(C.Pc, 6));
  NLines := 1;
  for I := 1 to Length(Text) do
    if Text[I] = #10 then
      Inc(NLines);
  Check('screen has 24 rows', NLines = 24, IntToStr(NLines));
  Check('banner renders from the bitmap',
    Pos('Commodore C900 diagnostics V1.0 (6/14/85)', Text) > 0, '');
  Check('memory-test line renders', Pos('Memory test: 1024K OK', Text) > 0,
    '');
  Check('CIO1 register-test line renders OK',
    Pos('CIO1 (U78) register test: OK', Text) > 0, '');
  Check('CIO2 register-test line renders OK',
    Pos('CIO2 (U66) register test: OK', Text) > 0, '');
  Check('SCC register-test line renders OK',
    Pos('SCC  (U74) register test: OK', Text) > 0, '');
  Check('MMU test line renders OK', Pos('MMU  (U2) test: OK', Text) > 0, '');
  C.Free;
end;

{ A code that is not in the font draws nothing, and drawing over a cell
  replaces it. }
procedure TestRendererEdges;
var
  V: THiResConsole;
  L0: string;
begin
  MakeSynthetic(V);
  V.Stamp(0, 2, Ord('A'));
  L0 := LineN(V.Text, 0);
  Check('stamped code without a template renders blank', L0[3] = ' ', L0);
  V.Stamp(0, 2, Ord('#'));
  L0 := LineN(V.Text, 0);
  Check('overwriting the cell with a known glyph decodes', L0[3] = '#', L0);
  V.Stamp(23, 63, Ord('|'));
  Check('corner cell (23,63) decodes', LineN(V.Text, 23)[64] = '|',
    LineN(V.Text, 23));
  V.Free;
end;

function RunVideoHires: Integer;
begin
  ResetCounts;
  TestConstants;
  TestGeometry;
  TestVramWindow;
  TestChargen;
  TestRenderer;
  TestRendererEdges;
  TestHiresGate;
  Result := Summary('video-hires');
end;

end.

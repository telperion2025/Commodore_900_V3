{$mode objfpc}{$H+}{$B+}
unit C900P.HiRes;

{ Hi-res console, standalone bite (P7 pulled forward; spec: C900P.HiRes
  implementation spec). 1024x800 1bpp bitmap at physical 0x3E0000
  (0x19000 bytes), MSB-left, bit 1 = lit. Two text consoles in the same
  bitmap: the ROM glyph console (64x24, chargen records in the
  interleaved boot image, ink = 1-bits, strict template match) and the
  Coherent kernel console (85x32, 12x25 cells, inverted polarity, kernel
  font found by structural signature scan). Adds pure-Pascal bitmap
  output (PBM P4 file + raw frame) - no GUI. Depends only on RTL +
  memory-law constants; records + manual ownership per house doctrine.
}

interface

uses
  Classes, SysUtils, Types;

const
  VRAM_BASE   = $3E0000;
  VRAM_SIZE   = $19000;
  SCANLINE    = $80;      { bytes per scanline (1024 px, 1 bpp) }
  ROW_BASE    = $1200;    { ROM console: offset of text row 0 }
  ROW_PITCH   = $1000;    { ROM console: bytes between rows (32 sl) }
  ROW_SCANLINES = 22;
  COLS        = 64;
  ROWS        = 24;
  CHARGEN     = $45FE;
  GLYPH_BYTES = 66;
  TPL_FIRST   = 9;        { first pixel word of a chargen record }
  TPL_ROWS    = 22;       { pixel words 9..30 }

  KCOLS       = 85;
  KROWS       = 32;
  KCELL_W     = 12;
  KCELL_H     = 25;
  KGLYPH_ROWS = 20;
  KGLYPH_TOP  = 5;
  KFONT_ENTRY = 50;
  KFONT_CODES = 128;
  KFONT_MIN_CODE = $20;

  SCREEN_W    = 1024;
  SCREEN_H    = 800;

type
  { Raised for an unusable boot image. }
  EHiRes = class(Exception);

  TVRAM  = array[0..VRAM_SIZE - 1] of Byte;
  TGlyph = array[0..TPL_ROWS - 1] of Word;       { ROM chargen template }
  KGlyph = array[0..KGLYPH_ROWS - 1] of Word;    { 12-bit kernel rows }
  TScreen = array of string;                     { decoded text lines }

  { A hi-res screen with the fonts needed to read text from it. This unit
    duplicates C900P.Video.Hires in a form that needs nothing else from the
    emulator, and only the test_hires suite uses it; the emulator uses the
    other one. }
  THiResConsole = record
    VRAM: TVRAM;  { the bitmap }
    Templates: array[$20..$7E] of TGlyph;        { ROM chargen }
    TemplateValid: array[$20..$7E] of Boolean;
    KernelTemplates: array[$20..$7F] of KGlyph;  { kernel font }
    KernelValid: array[$20..$7F] of Boolean;
    KernelFontBase: LongInt;                     { -1 = not loaded }
    HasRom, HasKernelFont: Boolean;
  end;

{ Clear the screen and forget both fonts. }
procedure HiResInit(var C: THiResConsole);
procedure HiResLoadChargen(var C: THiResConsole; const RomImage: array of Byte);
  { glyph records at 0x45FE (Commodore EPROMs) or wherever the 95 record
    tags are found (any other boot image, e.g. the synthetic ROM's own
    font); raises EHiRes on a short image or when no chargen is found }
function  HiResFindChargen(const RomImage: array of Byte): LongInt;
  { image offset of the 95 tagged glyph records, or -1 }
function  HiResLoadKernelFont(var C: THiResConsole;
           const Mem: array of Byte; Hint: LongInt): LongInt;
  { returns base, or -1 if not found (hint tried first) }
function  HiResScreenGeometry(const C: THiResConsole): TPoint;  { 64 x 24 }
function  HiResText(const C: THiResConsole): TScreen;
  { strict template match; blank cell -> ' '; multi-match -> lowest code;
    non-empty unmatched -> '?' }
function  HiResKernelText(const C: THiResConsole): TScreen;
  { all-ink-off cell -> ' '; match -> chr; else '?' (cursor) }
procedure HiResStamp(var C: THiResConsole; Row, Col: Byte; Code: Byte);
  { test helper: write one chargen glyph, as the ROM console does }
procedure HiResRenderPBM(const C: THiResConsole; const FileName: string);
  { PBM P4: 'P4\n1024 800\n' + 800 rows x 128 bytes, bit 1 = black (ink) }
procedure HiResRenderBytes(const C: THiResConsole; var OutBuf);
  { raw 102400-byte frame (VRAM as-is; bit 1 = lit) into a caller buffer }

implementation

procedure HiResInit(var C: THiResConsole);
var
  Code: Integer;
begin
  FillChar(C.VRAM, SizeOf(C.VRAM), 0);
  for Code := $20 to $7E do
    C.TemplateValid[Code] := False;
  for Code := $20 to $7F do
    C.KernelValid[Code] := False;
  C.KernelFontBase := -1;
  C.HasRom := False;
  C.HasKernelFont := False;
end;

{ True if all 95 printable characters have a tagged glyph record, counting
  from Base. }
function ChargenAt(const Rom: array of Byte; Base: LongWord): Boolean;
var
  Code: Integer;
  B: LongWord;
begin
  Result := False;
  if Base + LongWord(GLYPH_BYTES) * $7F > LongWord(Length(Rom)) then
    Exit;
  for Code := $20 to $7E do
  begin
    B := Base + LongWord(Code) * GLYPH_BYTES;
    if (Rom[B + 8] <> Code) or (Rom[B + 9] <> $10) then
      Exit;
  end;
  Result := True;
end;

{ Try the known place first, then every offset. }
function HiResFindChargen(const RomImage: array of Byte): LongInt;
var
  B: LongWord;
begin
  if ChargenAt(RomImage, CHARGEN) then
    Exit(CHARGEN);
  B := 0;
  while B + LongWord(GLYPH_BYTES) * $7F <= LongWord(Length(RomImage)) do
  begin
    if ChargenAt(RomImage, B) then
      Exit(B);
    Inc(B);
  end;
  Result := -1;
end;

{ Copy the pixel words of each glyph record. }
procedure HiResLoadChargen(var C: THiResConsole; const RomImage: array of Byte);
var
  Code, I: Integer;
  Base: LongWord;
  Found: LongInt;
begin
  if Length(RomImage) < GLYPH_BYTES * $7F then
    raise EHiRes.Create('boot image too small for the chargen');
  Found := HiResFindChargen(RomImage);
  if Found < 0 then
    raise EHiRes.Create(
      'boot image has no chargen (no 95 records tagged (code<<8)|0x10)');
  for Code := $20 to $7E do
  begin
    Base := LongWord(Found) + LongWord(Code) * GLYPH_BYTES;
    for I := 0 to TPL_ROWS - 1 do
      C.Templates[Code][I] :=
        (Word(RomImage[Base + 2 * (TPL_FIRST + I)]) shl 8) or
        RomImage[Base + 2 * (TPL_FIRST + I) + 1];
    C.TemplateValid[Code] := True;
  end;
  C.HasRom := True;
end;

{ The kernel font has no marker, so it is recognised by its shape: the
  space is blank, the letter l is not, and characters 46 to 127 leave their
  last 5 lines empty. }
function KernelFontValid(const Mem: array of Byte; Base: LongInt): Boolean;
var
  Code, R: Integer;
  E: LongInt;
  AnyL, AnyTail: Boolean;
begin
  if (Base < 0) or (Base + KFONT_CODES * KFONT_ENTRY > Length(Mem)) then
    Exit(False);
  E := Base + $20 * KFONT_ENTRY;
  for R := 0 to KFONT_ENTRY - 1 do
    if Mem[E + R] <> 0 then
      Exit(False);
  E := Base + 108 * KFONT_ENTRY;
  AnyL := False;
  for R := 0 to KFONT_ENTRY - 1 do
    if Mem[E + R] <> 0 then
      AnyL := True;
  if not AnyL then
    Exit(False);
  for Code := 46 to KFONT_CODES - 1 do
  begin
    E := Base + Code * KFONT_ENTRY + 2 * KGLYPH_ROWS;
    AnyTail := False;
    for R := 0 to 2 * (KCELL_H - KGLYPH_ROWS) - 1 do
      if Mem[E + R] <> 0 then
        AnyTail := True;
    if AnyTail then
      Exit(False);
  end;
  Result := True;
end;

{ The font's space is 50 zero bytes, so each such run in memory is a
  candidate. Work back from it to where character 0 would be and test that. }
function KernelFontScan(const Mem: array of Byte; Hint: LongInt): LongInt;
var
  Pos, Run: LongWord;
  Base: Int64;
begin
  if KernelFontValid(Mem, Hint) then
    Exit(Hint);
  Pos := 0;
  Run := 0;
  while Pos < LongWord(Length(Mem)) do
  begin
    if Mem[Pos] = 0 then
    begin
      Inc(Run);
      if Run >= KFONT_ENTRY then
      begin
        Base := Int64(Pos) - KFONT_ENTRY + 1 - $20 * KFONT_ENTRY;
        if (Base >= 0) and KernelFontValid(Mem, Base) then
          Exit(Base);
      end;
    end
    else
      Run := 0;
    Inc(Pos);
  end;
  Result := -1;
end;

{ Load the glyphs from printable characters up. Each line is 12 bits, at
  the top of a word. }
function HiResLoadKernelFont(var C: THiResConsole; const Mem: array of Byte;
  Hint: LongInt): LongInt;
var
  Code, R: Integer;
  E: LongInt;
begin
  Result := KernelFontScan(Mem, Hint);
  if Result < 0 then
    Exit;
  C.KernelFontBase := Result;
  for Code := KFONT_MIN_CODE to KFONT_CODES - 1 do
  begin
    E := Result + Code * KFONT_ENTRY;
    for R := 0 to KGLYPH_ROWS - 1 do
      C.KernelTemplates[Code][R] :=
        ((LongWord(Mem[E + 2 * R]) shl 8) or Mem[E + 2 * R + 1]) shr 4;
    C.KernelValid[Code] := True;
  end;
  C.HasKernelFont := True;
end;

function HiResScreenGeometry(const C: THiResConsole): TPoint;
begin
  Result := Point(COLS, ROWS);
end;

{ The pixels of one 16 x 22 cell of the ROM's screen. }
procedure CellWords(const C: THiResConsole; Row, Col: LongWord;
  out W: TGlyph);
var
  Base, S: LongWord;
begin
  Base := ROW_BASE + Row * ROW_PITCH + Col * 2;
  for S := 0 to ROW_SCANLINES - 1 do
    W[S] := (Word(C.VRAM[Base + S * SCANLINE]) shl 8) or
            C.VRAM[Base + S * SCANLINE + 1];
end;

{ The character these pixels are, or -1. }
function TemplateCode(const C: THiResConsole; const W: TGlyph): Integer;
var
  Code, J: Integer;
  Match: Boolean;
begin
  { linear scan in ascending code order keeps the first (lowest) match -
    identical semantics to the Python reverse dict }
  for Code := $20 to $7E do
  begin
    if not C.TemplateValid[Code] then
      Continue;
    Match := True;
    for J := 0 to TPL_ROWS - 1 do
      if C.Templates[Code][J] <> W[J] then
      begin
        Match := False;
        Break;
      end;
    if Match then
      Exit(Code);
  end;
  Result := -1;
end;

{ Decode the ROM's screen a cell at a time. }
function HiResText(const C: THiResConsole): TScreen;
var
  R, Cc, S: LongWord;
  W: TGlyph;
  Any: Boolean;
  Code: Integer;
  Line: string;
begin
  SetLength(Result, ROWS);
  for R := 0 to ROWS - 1 do
  begin
    Line := '';
    for Cc := 0 to COLS - 1 do
    begin
      CellWords(C, R, Cc, W);
      Any := False;
      for S := 0 to TPL_ROWS - 1 do
        if W[S] <> 0 then
          Any := True;
      if not Any then
        Line := Line + ' '
      else
      begin
        Code := TemplateCode(C, W);
        if Code >= 0 then
          Line := Line + Chr(Code)
        else
          Line := Line + '?';
      end;
    end;
    Result[R] := Line;
  end;
end;

{ The pixels of one 12 x 20 cell of the kernel's screen. They are collected
  bit by bit because the cells do not start on byte boundaries. }
procedure KernelCellRows(const C: THiResConsole; Row, Col: LongWord;
  out R: KGlyph);
var
  I, RI: LongWord;
  Px0, Sl, P, Bit, V: LongWord;
begin
  for RI := 0 to KGLYPH_ROWS - 1 do
  begin
    V := 0;
    Px0 := Col * KCELL_W;
    Sl := (Row * KCELL_H + KGLYPH_TOP + RI) * SCANLINE;
    for I := 0 to KCELL_W - 1 do
    begin
      P := Px0 + I;
      Bit := (C.VRAM[Sl + P div 8] shr (7 - P mod 8)) and 1;
      V := (V shl 1) or (1 - Bit);   { inverted polarity: ink = 0-bit }
    end;
    R[RI] := V;
  end;
end;

{ The character these pixels are in the kernel's font, or -1. }
function KernelCode(const C: THiResConsole; const R: KGlyph): Integer;
var
  Code, J: Integer;
  Match: Boolean;
begin
  for Code := KFONT_MIN_CODE to KFONT_CODES - 1 do
  begin
    if not C.KernelValid[Code] then
      Continue;
    Match := True;
    for J := 0 to KGLYPH_ROWS - 1 do
      if C.KernelTemplates[Code][J] <> R[J] then
      begin
        Match := False;
        Break;
      end;
    if Match then
      Exit(Code);
  end;
  Result := -1;
end;

{ Decode the kernel's screen a cell at a time. }
function HiResKernelText(const C: THiResConsole): TScreen;
var
  R, Cc, RI: LongWord;
  Rows: KGlyph;
  AllBlank: Boolean;
  Code: Integer;
  Line: string;
begin
  SetLength(Result, KROWS);
  for R := 0 to KROWS - 1 do
  begin
    Line := '';
    for Cc := 0 to KCOLS - 1 do
    begin
      KernelCellRows(C, R, Cc, Rows);
      AllBlank := True;
      for RI := 0 to KGLYPH_ROWS - 1 do
        if Rows[RI] <> $FFF then  { an empty cell is all ones after the inversion }
          AllBlank := False;
      if AllBlank then
        Line := Line + ' '
      else
      begin
        Code := KernelCode(C, Rows);
        if Code >= 0 then
          Line := Line + Chr(Code)
        else
          Line := Line + '?';
      end;
    end;
    Result[R] := Line;
  end;
end;

{ Copy a glyph into the bitmap. }
procedure HiResStamp(var C: THiResConsole; Row, Col: Byte; Code: Byte);
var
  Base, S: LongWord;
begin
  Base := ROW_BASE + LongWord(Row) * ROW_PITCH + LongWord(Col) * 2;
  for S := 0 to ROW_SCANLINES - 1 do
  begin
    C.VRAM[Base + S * SCANLINE] := C.Templates[Code][S] shr 8;
    C.VRAM[Base + S * SCANLINE + 1] := C.Templates[Code][S] and $FF;
  end;
end;

{ The bitmap is already in PBM's pixel order, so it is written as it
  stands. }
procedure HiResRenderPBM(const C: THiResConsole; const FileName: string);
var
  Fs: TFileStream;
  Header: AnsiString;
begin
  Fs := TFileStream.Create(FileName, fmCreate);
  try
    Header := 'P4' + #10 + IntToStr(SCREEN_W) + ' ' + IntToStr(SCREEN_H) + #10;
    Fs.WriteBuffer(Header[1], Length(Header));
    Fs.WriteBuffer(C.VRAM[0], VRAM_SIZE);
  finally
    Fs.Free;
  end;
end;

procedure HiResRenderBytes(const C: THiResConsole; var OutBuf);
begin
  Move(C.VRAM[0], OutBuf, VRAM_SIZE);
end;

end.

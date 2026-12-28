{$mode objfpc}{$H+}{$B+}
{ The corpus is a text file. Its first line names the format, then follow
  the cases:

   CASE number
   REGS r0 ... r15       registers at the start
   FCW flags             flag word at the start
   PROG n w1 ... wn      the program, n words
   STEPS n               number of steps to compare
   T pc fcw r0 ... r15 halt hash     one line per step, state after it
   ENDCASE

  All numbers are hexadecimal, except the counts and the halt flag. }
program diffcheck;

{ Phase B differential replay (spec 01 section 9): replays the
  committed golden corpus (tests/data/diffcorpus.txt, emitted by
  tools/make_diffcorpus.py from the Python oracle @ 0c58b81) on the
  Pascal Z8001 core and compares per-step pc, FCW, rw[0..15], halt
  and the FNV-1a-64 hash of mem[0..0xFFFF]. Exit 0 iff zero
  divergence.

  Usage: diffcheck [corpus_path]
}

uses
  SysUtils, Classes, C900P.Cpu.K, C900P.Cpu;

const
  LOAD_ADDR = $1000;  { where each program is loaded }
  HASH_HI = $10000;  { the hash covers memory up to here }

var
  Lines: TStringList;
  Cases, StepsCompared, Divergences: LongWord;

{ Split a line at its spaces into T and return the number of words in N. }
procedure Tokens(const S: string; var T: array of string; out N: Integer);
var
  P: Integer;
  Cur: string;
begin
  N := 0;
  P := 1;
  while P <= Length(S) do
  begin
    while (P <= Length(S)) and (S[P] = ' ') do
      Inc(P);
    Cur := '';
    while (P <= Length(S)) and (S[P] <> ' ') do
    begin
      Cur := Cur + S[P];
      Inc(P);
    end;
    if Cur <> '' then
    begin
      T[N] := Cur;
      Inc(N);
    end;
  end;
end;

{ Read a hexadecimal number. }
function Hx(const S: string): LongWord;
begin
  Result := StrToInt('$' + S);
end;

{ Read a hexadecimal number of 64 bits, which StrToInt cannot hold. }
function HexQ(const S: string): QWord;
var
  I: Integer;
  C: Char;
  D: QWord;
begin
  Result := 0;
  for I := 1 to Length(S) do
  begin
    C := UpCase(S[I]);
    if (C >= '0') and (C <= '9') then
      D := Ord(C) - Ord('0')
    else
      D := Ord(C) - Ord('A') + 10;
    Result := (Result shl 4) or D;
  end;
end;

{ FNV-1a hash (64 bit) of the first 64 KB of memory. Comparing one number
  replaces a copy of the memory for each step. }
function Fnv64(C: TCore): QWord;
var
  I: LongWord;
  H: QWord;
begin
  H := QWord($cbf29ce484222325);
  for I := 0 to HASH_HI - 1 do
    H := (H xor C.Mem^[I]) * QWord($100000001b3);
  Result := H;
end;

{ Read one case from line LineIdx on, run it and compare every step. On
  return LineIdx is behind the line ENDCASE. A difference is reported and
  counted, and the comparison goes on, because the following steps show how
  the error spreads. }
procedure RunCase(Idx: LongWord; var LineIdx: Integer);
var
  T: array[0..40] of string;
  N, R, W, S, I: Integer;
  Regs: array[0..15] of Word;
  Fcw: Word;
  Prog: array of Word;
  Steps, EndAddr: LongWord;
  C: TCore;
  ExpectPc, ExpectFcw, ExpectHalt: LongWord;
  ExpectHash: QWord;
  Ok: Boolean;
begin
  Inc(Cases);
  Tokens(Lines[LineIdx], T, N);
  Inc(LineIdx);
  Tokens(Lines[LineIdx], T, N);
  { T[0] is the keyword of the line, so the values start at T[1]. }
  for R := 0 to 15 do
    Regs[R] := Hx(T[R + 1]);
  Inc(LineIdx);
  Tokens(Lines[LineIdx], T, N);
  Fcw := Hx(T[1]);
  Inc(LineIdx);
  Tokens(Lines[LineIdx], T, N);
  W := StrToInt(T[1]);
  SetLength(Prog, W);
  for I := 0 to W - 1 do
    Prog[I] := Hx(T[I + 2]);
  Inc(LineIdx);
  Tokens(Lines[LineIdx], T, N);
  Steps := StrToInt(T[1]);
  Inc(LineIdx);
  C := TCore.Create;
  try
    for R := 0 to 15 do
      C.Regs[R] := Regs[R];
    C.Fcw := Fcw;
    C.Pc := LOAD_ADDR;
    for I := 0 to W - 1 do
    begin
      { The Z8001 stores the high byte first. }
      C.Mem^[LOAD_ADDR + 2 * I] := (Prog[I] shr 8) and $FF;
      C.Mem^[LOAD_ADDR + 2 * I + 1] := Prog[I] and $FF;
    end;
    EndAddr := LOAD_ADDR + 2 * W;
    S := 0;
    while S < Integer(Steps) do
    begin
      { The recording stopped when the program halted or left its own code,
        so stop at the same point. }
      if C.Halt or (C.Pc < LOAD_ADDR) or (C.Pc >= EndAddr) then
        Break;
      Step(C);
      Inc(S);
      Inc(StepsCompared);
      Tokens(Lines[LineIdx], T, N);
      Inc(LineIdx);
      ExpectPc := Hx(T[1]);
      ExpectFcw := Hx(T[2]);
      ExpectHalt := StrToInt(T[19]);
      ExpectHash := HexQ(T[20]);
      Ok := (C.Pc = ExpectPc) and (C.Fcw = ExpectFcw) and
            (C.Halt = (ExpectHalt = 1)) and (Fnv64(C) = ExpectHash);
      for R := 0 to 15 do
        if C.Regs[R] <> Hx(T[R + 3]) then
          Ok := False;
      if not Ok then
      begin
        Inc(Divergences);
        WriteLn('DIVERGENCE case ', Idx, ' step ', S,
          ': pc=', IntToHex(C.Pc, 6), '/', IntToHex(ExpectPc, 6),
          ' fcw=', IntToHex(C.Fcw, 4), '/', IntToHex(ExpectFcw, 4),
          ' hash=', IntToHex(Fnv64(C), 16), '/', IntToHex(ExpectHash, 16));

      end;
    end;
    { Both emulators must also agree on where the program ends. }
    if S <> Integer(Steps) then
    begin
      Inc(Divergences);
      WriteLn('DIVERGENCE case ', Idx, ': step count ', S, ' != ', Steps);
    end;
  finally
    C.Free;
  end;
  { Skip lines that were not used because the program ended early. }
  while (LineIdx < Lines.Count) and (Lines[LineIdx] <> 'ENDCASE') do
    Inc(LineIdx);
  Inc(LineIdx);
end;

var
  Path: string;
  I: Integer;
  T: array[0..4] of string;
  N: Integer;
begin
  Path := 'tests/data/diffcorpus.txt';
  if ParamCount >= 1 then
    Path := ParamStr(1);
  if not FileExists(Path) then
  begin
    WriteLn('diffcheck: corpus not found: ', Path);
    Halt(2);
  end;
  Lines := TStringList.Create;
  try
    Lines.LoadFromFile(Path);
    Cases := 0;
    StepsCompared := 0;
    Divergences := 0;
    if Lines.Count = 0 then
    begin
      WriteLn('diffcheck: empty corpus');
      Halt(2);
    end;
    Tokens(Lines[0], T, N);
    if (N < 2) or (T[0] <> 'C900P-DIFFCORPUS') then
    begin
      WriteLn('diffcheck: bad corpus header');
      Halt(2);
    end;
    I := 1;
    while I < Lines.Count do
    begin
      Tokens(Lines[I], T, N);
      if (N >= 1) and (T[0] = 'CASE') then
        RunCase(StrToInt(T[1]), I)
      else
        Inc(I);
    end;
    WriteLn('diffcorpus: ', Cases, ' cases, ', StepsCompared,
      ' steps compared, ', Divergences, ' divergences');
    if Divergences > 0 then
      Halt(1);
  finally
    Lines.Free;
  end;
end.

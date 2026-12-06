{$mode objfpc}{$H+}{$B+}
unit z8001_kit;

{ Shared test kit (ports tests/_z8001_kit.py): check/summary accounting
  in the house print format, the asm() assembler port, and the
  fresh/load/step/seg_pair harness helpers.
}

interface

uses
  Classes, SysUtils,
  C900P.Cpu.K, C900P.Cpu;

var
  PassCount: Integer;
  FailCount: Integer;

procedure Check(const Label_: string; Cond: Boolean; const Detail: string = '');
procedure ResetCounts;
function Summary(const SuiteName: string): Integer;

function Hex16(V: Word): string;
function Hex8(V: Byte): string;

type
  TAsmF = record
    S, D, I, C, X, Imm, A, R, B, Dsp: Integer;
  end;

function AsmWord(const Handler: string; S: Integer = -1; D: Integer = -1;
  I: Integer = -1; C: Integer = -1; X: Integer = -1; Imm: Integer = 0;
  A: Integer = -1; R: Integer = -1; B: Integer = -1; Dsp: Integer = 0): Word;

function Fresh: TCore;
function FreshEdge: TCore;
procedure Load(C: TCore; const Words: array of Word; Addr: LongWord = 0);
procedure Step1(C: TCore; const Words: array of Word; Addr: LongWord = 0);
procedure SegPair(C: TCore; Pair: Integer; Seg: Word; Off: Word);

implementation

procedure Check(const Label_: string; Cond: Boolean; const Detail: string);
begin
  if Cond then
    Inc(PassCount)
  else
  begin
    Inc(FailCount);
    WriteLn('FAIL: ', Label_, ' ', Detail);
  end;
end;

procedure ResetCounts;
begin
  PassCount := 0;
  FailCount := 0;
end;

function Summary(const SuiteName: string): Integer;
begin
  WriteLn(SuiteName, ': ', PassCount, ' pass, ', FailCount, ' fail, 0 skipped');
  if FailCount > 0 then
    Result := 1
  else
    Result := 0;
end;

function Hex16(V: Word): string;
begin
  Result := IntToHex(V, 4);
end;

function Hex8(V: Byte): string;
begin
  Result := IntToHex(V, 2);
end;

function HexVal(Ch: Char): Integer;
begin
  if (Ch >= '0') and (Ch <= '9') then
    Result := Ord(Ch) - Ord('0')
  else
    Result := Ord(UpCase(Ch)) - Ord('A') + 10;
end;

function SplitToks(const S: string): TStringList;
var
  Rest: string;
  P: Integer;
begin
  Result := TStringList.Create;
  Rest := S;
  while Rest <> '' do
  begin
    P := Pos('_', Rest);
    if P = 0 then
    begin
      Result.Add(Rest);
      Rest := '';
    end
    else
    begin
      Result.Add(Copy(Rest, 1, P - 1));
      Rest := Copy(Rest, P + 1, MaxInt);
    end;
  end;
end;

function FieldVal(Letter: Char; S, D, I, C, X, A, R, B: Integer): Integer;
begin
  case Letter of
    's': Result := S;
    'd': Result := D;
    'a': Result := A;
    'r': Result := R;
    'b': Result := B;
  else Result := C;
  end;
  if Result < 0 then
    Result := 0;
end;

function AsmWord(const Handler: string; S, D, I, C, X, Imm, A, R, B,
  Dsp: Integer): Word;
var
  Toks: TStringList;
  Prefix: string;
  K, J, Idx, V, Shift: Integer;
  Tok: string;
  AllHex: Boolean;
begin
  Toks := SplitToks(Handler);
  try
    Prefix := Copy(Toks[0], 2, MaxInt);
    Result := 0;
    Idx := 3;
    for J := 1 to Length(Prefix) do
    begin
      Result := Result or (Word(HexVal(Prefix[J])) shl (4 * Idx));
      Dec(Idx);
    end;
    for K := 1 to Toks.Count - 1 do
    begin
      Tok := Toks[K];
      if (Handler = 'ZC_dddd_imm8') and (Tok = 'imm8') then
      begin
        Result := Result or (Word(Imm) and $FF);
        Break;
      end;
      if (Tok = 'imm8') or (Tok = 'imm16') or (Tok = 'imm32') or
         (Tok = 'addr') then
        Break;
      if (Tok = 'dsp8') or (Tok = 'dsp12') then
      begin
        if Tok = 'dsp8' then
          Result := Result or (Word(Dsp) and $FF)
        else
          Result := Result or (Word(Dsp) and $FFF);
        Break;
      end;
      if (Tok = '0dsp7') or (Tok = '1dsp7') then
      begin
        Result := Result or (Word(Dsp) and $7F);
        if Tok = '1dsp7' then
          Result := Result or $80;
        Break;
      end;
      if (Tok = 'dddd') or (Tok = 'ssss') or (Tok = 'aaaa') or
         (Tok = 'rrrr') or (Tok = 'bbbb') or (Tok = 'ddN0') or
         (Tok = 'ssN0') then
        V := FieldVal(Tok[1], S, D, I, C, X, A, R, B)
      else if Tok = 'cccc' then
        V := C
      else if (Tok = 'imm4') or (Tok = 'imm4m1') or (Tok = 'nmin1') or
              (Tok = 'imm1or2') then
        V := I
      else if (Tok = 'x000') or (Tok = 'xxxx') then
        V := X
      else if Tok = '0ccc' then
        V := C
      else if Tok = '1ccc' then
        V := 8 or C
      else if (Tok = '00ii') or (Tok = '01ii') then
        V := (Ord(Tok[2]) - Ord('0')) * 4 or (I and 3)
      else if (Tok = '00I0') or (Tok = '01I0') or (Tok = '10I0') or
              (Tok = '11I0') then
        V := ((Ord(Tok[1]) - Ord('0')) * 2 + (Ord(Tok[2]) - Ord('0'))) * 4 or
             ((I and 1) * 2)
      else if Length(Tok) = 4 then
      begin
        AllHex := True;
        for J := 1 to Length(Tok) do
          if not (UpCase(Tok[J]) in ['0'..'9', 'A'..'F']) then
            AllHex := False;
        if AllHex then
          V := (Ord(Tok[1]) - Ord('0')) * 8 + (Ord(Tok[2]) - Ord('0')) * 4 +
               (Ord(Tok[3]) - Ord('0')) * 2 + (Ord(Tok[4]) - Ord('0'))
        else
          raise EMachineError.Create('unhandled token ' + Tok + ' in ' + Handler);
      end
      else
        raise EMachineError.Create('unhandled token ' + Tok + ' in ' + Handler);
      if Idx < 0 then
        Break;
      Shift := 4 * Idx;
      Result := Result or (Word(V and 15) shl Shift);
      Dec(Idx);
    end;
  finally
    Toks.Free;
  end;
end;

function Fresh: TCore;
begin
  Result := TCore.Create;
end;

function FreshEdge: TCore;
begin
  Result := TCore.Create;
  Result.Fcw := 0;
end;

procedure Load(C: TCore; const Words: array of Word; Addr: LongWord);
var
  I: Integer;
  A: LongWord;
begin
  A := Addr;
  for I := 0 to High(Words) do
  begin
    C.Mem^[A] := (Words[I] shr 8) and $FF;
    C.Mem^[A + 1] := Words[I] and $FF;
    A := A + 2;
  end;
end;

procedure Step1(C: TCore; const Words: array of Word; Addr: LongWord);
begin
  Load(C, Words, Addr);
  C.Pc := Addr;
  Step(C);
end;

procedure SegPair(C: TCore; Pair: Integer; Seg: Word; Off: Word);
begin
  C.SetRw(Pair and $E, (Seg and $7F) shl 8);
  C.SetRw((Pair and $E) or 1, Off and $FFFF);
end;

end.

{$mode objfpc}{$H+}{$B+}
unit test_conformance;

{ Conformance suite (ports tests/test_z8001_conformance.py @ 0c58b81).
  M1 covers the ALU / logic / inc-dec / mem-dst / LD / ex / stack / bit
  groups; the remaining groups (mult/div, shifts, rotates, block,
  branches, traps) land as their families are ported. House format:
  FAIL lines per case, then '<suite>: <n> pass, <n> fail, <n> skipped'.
}

interface

function RunConformance: Integer;

implementation

uses
  Classes, SysUtils,
  C900P.Cpu.K, C900P.Cpu, C900P.Cpu.Ops;

var
  PassCount: Integer;
  FailCount: Integer;

procedure Check(const Label_: string; Cond: Boolean; const Detail: string = '');
begin
  if Cond then
    Inc(PassCount)
  else
  begin
    Inc(FailCount);
    WriteLn('FAIL: ', Label_, ' ', Detail);
  end;
end;

function Hex16(V: Word): string;
begin
  Result := IntToHex(V, 4);
end;

{ ---- assembler: port of the suite's asm() -------------------------- }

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

function AsmWord(const Handler: string; S: Integer = -1; D: Integer = -1;
  I: Integer = -1; C: Integer = -1; X: Integer = -1; Imm: Integer = 0;
  A: Integer = -1; R: Integer = -1; B: Integer = -1; Dsp: Integer = 0): Word;
var
  Toks: TStringList;
  Prefix: string;
  K, J, Idx, V, Shift: Integer;
  Tok: string;
  Ch: Char;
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
      else if (Length(Tok) = 4) then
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

{ ---- harness: port of fresh()/load()/step()/seg_pair() ------------- }

function Fresh: TCore;
begin
  Result := TCore.Create;
end;

procedure Load(C: TCore; const Words: array of Word; Addr: LongWord = 0);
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

procedure Step1(C: TCore; const Words: array of Word; Addr: LongWord = 0);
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

{ ---- test groups ---------------------------------------------------- }

procedure TestAluReg;
var
  C: TCore;
begin
  C := Fresh;
  C.SetRw(3, $1234);
  C.SetRw(5, $0002);
  Step1(C, [AsmWord('Z81_ssss_dddd', 3, 5, -1, -1, -1, 0, -1, -1, -1)]);
  Check('add rd,rs', C.Rw(5) = $1236, Hex16(C.Rw(5)));
  C.Free;

  C := Fresh;
  C.SetRb(1, $F0);
  C.SetRb(9, $10);
  Step1(C, [AsmWord('Z80_ssss_dddd', 1, 9, -1, -1, -1, 0, -1, -1, -1)]);
  Check('addb rbd,rbs', C.Rb(9) = $00, Hex16(C.Rb(9)));
  Check('addb C', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  C.Free;

  C := Fresh;
  C.SetRw(3, 7);
  C.SetRw(4, 5);
  Step1(C, [AsmWord('Z83_ssss_dddd', 3, 4, -1, -1, -1, 0, -1, -1, -1)]);
  Check('sub rd,rs', C.Rw(4) = $FFFE, Hex16(C.Rw(4)));
  Check('sub C', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  C.Free;

  C := Fresh;
  C.SetRw(3, $7FFF);
  C.SetRw(4, 1);
  Step1(C, [AsmWord('ZB5_ssss_dddd', 3, 4, -1, -1, -1, 0, -1, -1, -1)]);
  Check('adc rd,rs', C.Rw(4) = $8000, Hex16(C.Rw(4)));
  Check('adc PV', (C.Fcw and F_PV) <> 0, Hex16(C.Fcw));
  C.Free;

  C := Fresh;
  C.Fcw := C.Fcw or F_C;
  C.SetRw(3, 0);
  C.SetRw(4, 0);
  Step1(C, [AsmWord('ZB7_ssss_dddd', 3, 4, -1, -1, -1, 0, -1, -1, -1)]);
  Check('sbc rd,rs', C.Rw(4) = $FFFF, Hex16(C.Rw(4)));
  C.Free;
end;

procedure TestAluImm;
var
  C: TCore;
begin
  C := Fresh;
  C.SetRw(2, $0010);
  Step1(C, [AsmWord('Z01_0000_dddd_imm16', -1, 2, -1, -1, -1, 0, -1, -1, -1), $0020]);
  Check('add rd,imm16', C.Rw(2) = $30, Hex16(C.Rw(2)));
  C.Free;

  C := Fresh;
  C.SetRw(2, $1234);
  Step1(C, [AsmWord('Z0B_0000_dddd_imm16', -1, 2, -1, -1, -1, 0, -1, -1, -1), $1234]);
  Check('cp rd,imm16 Z', (C.Fcw and F_Z) <> 0, Hex16(C.Fcw));
  Check('cp no writeback', C.Rw(2) = $1234, Hex16(C.Rw(2)));
  C.Free;
end;

procedure TestLogic;
var
  C: TCore;
begin
  C := Fresh;
  C.SetRw(3, $0F0F);
  Step1(C, [AsmWord('Z85_ssss_dddd', 3, 4, -1, -1, -1, 0, -1, -1, -1)]);
  C.SetRw(3, $00FF);
  Step1(C, [AsmWord('Z87_ssss_dddd', 3, 4, -1, -1, -1, 0, -1, -1, -1)]);
  Check('or+and', C.Rw(4) = $000F, Hex16(C.Rw(4)));
  Step1(C, [AsmWord('Z89_ssss_dddd', 4, 4, -1, -1, -1, 0, -1, -1, -1)]);
  Check('xor self', (C.Rw(4) = 0) and ((C.Fcw and F_Z) <> 0), Hex16(C.Rw(4)));
  C.Free;
end;

procedure TestAluIr;
var
  C: TCore;
begin
  C := Fresh;
  SegPair(C, 2, 3, $0040);
  C.WrW($030040, $0100);
  C.SetRw(4, $0021);
  Step1(C, [AsmWord('Z01_ssN0_dddd', 2, 4, -1, -1, -1, 0, -1, -1, -1)]);
  Check('add rd,@rs', C.Rw(4) = $0121, Hex16(C.Rw(4)));
  C.Free;
end;

procedure TestAluMemImm;
var
  C: TCore;
begin
  C := Fresh;
  SegPair(C, 4, 3, $0080);
  C.WrW($030080, $0055);
  Step1(C, [AsmWord('Z0D_ddN0_0001_imm16', -1, 4, -1, -1, -1, 0, -1, -1, -1), $0055]);
  Check('cp @rd,imm16 Z', (C.Fcw and F_Z) <> 0, Hex16(C.Fcw));
  C.Free;
end;

procedure TestIncDec;
var
  C: TCore;
begin
  C := Fresh;
  C.SetRw(3, $00FF);
  Step1(C, [AsmWord('ZA9_dddd_imm4m1', -1, 3, 0, -1, -1, 0, -1, -1, -1)]);
  Check('inc rd,1', C.Rw(3) = $0100, Hex16(C.Rw(3)));
  C.Free;

  C := Fresh;
  C.SetRw(3, 10);
  Step1(C, [AsmWord('ZA9_dddd_imm4m1', -1, 3, 2, -1, -1, 0, -1, -1, -1)]);
  Check('inc rd,3', C.Rw(3) = 13, Hex16(C.Rw(3)));
  C.Free;

  C := Fresh;
  C.SetRw(3, 5);
  Step1(C, [AsmWord('ZAB_dddd_imm4m1', -1, 3, 1, -1, -1, 0, -1, -1, -1)]);
  Check('dec rd,2', C.Rw(3) = 3, Hex16(C.Rw(3)));
  Check('dec leaves C', (C.Fcw and F_C) = 0, Hex16(C.Fcw));
  C.Free;
end;

procedure TestNegComClr;
var
  C: TCore;
begin
  C := Fresh;
  C.SetRw(2, $0005);
  Step1(C, [AsmWord('Z8D_dddd_0010', -1, 2, -1, -1, -1, 0, -1, -1, -1)]);
  Check('neg rd', C.Rw(2) = $FFFB, Hex16(C.Rw(2)));
  C.Free;

  C := Fresh;
  C.SetRw(2, $00FF);
  Step1(C, [AsmWord('Z8D_dddd_0000', -1, 2, -1, -1, -1, 0, -1, -1, -1)]);
  Check('com rd', C.Rw(2) = $FF00, Hex16(C.Rw(2)));
  C.Free;

  C := Fresh;
  C.SetRw(2, $BEEF);
  Step1(C, [AsmWord('Z8D_dddd_1000', -1, 2, -1, -1, -1, 0, -1, -1, -1)]);
  Check('clr rd', C.Rw(2) = 0, Hex16(C.Rw(2)));
  C.Free;
end;

procedure TestTestTset;
var
  C: TCore;
begin
  C := Fresh;
  C.SetRw(2, $0100);
  Step1(C, [AsmWord('Z8D_dddd_0100', -1, 2, -1, -1, -1, 0, -1, -1, -1)]);
  Check('test rd Z clear', (C.Fcw and F_Z) = 0, Hex16(C.Fcw));
  C.Free;

  C := Fresh;
  SegPair(C, 4, 3, $0060);
  C.WrW($030060, $8000);
  Step1(C, [AsmWord('Z0D_ddN0_0110', -1, 4, -1, -1, -1, 0, -1, -1, -1)]);
  Check('tset mem', C.RdW($030060) = $FFFF, Hex16(C.RdW($030060)));
  Check('tset S', (C.Fcw and F_S) <> 0, Hex16(C.Fcw));
  C.Free;
end;

procedure TestLd;
var
  C: TCore;
begin
  C := Fresh;
  C.SetRw(3, $1234);
  Step1(C, [AsmWord('ZA1_ssss_dddd', 3, 4, -1, -1, -1, 0, -1, -1, -1)]);
  Check('ld rd,rs', C.Rw(4) = $1234, Hex16(C.Rw(4)));
  C.Free;

  C := Fresh;
  Step1(C, [AsmWord('Z21_0000_dddd_imm16', -1, 7, -1, -1, -1, 0, -1, -1, -1), $BEEF]);
  Check('ld rd,imm16', C.Rw(7) = $BEEF, Hex16(C.Rw(7)));
  C.Free;

  C := Fresh;
  Step1(C, [AsmWord('ZC_dddd_imm8', -1, 10, -1, -1, -1, $5A, -1, -1, -1)]);
  Check('ldb rbd,imm8 (ZC)', C.Rb(10) = $5A, Hex16(C.Rb(10)));
  C.Free;

  C := Fresh;
  C.SetRb(1, $77);
  Step1(C, [AsmWord('ZA0_ssss_dddd', 1, 10, -1, -1, -1, 0, -1, -1, -1)]);
  Check('ldb rbd,rbs', C.Rb(10) = $77, Hex16(C.Rb(10)));
  C.Free;

  C := Fresh;
  Step1(C, [AsmWord('ZBD_dddd_imm4', -1, 5, 9, -1, -1, 0, -1, -1, -1)]);
  Check('ldk rd,imm4', C.Rw(5) = 9, Hex16(C.Rw(5)));
  C.Free;
end;

procedure TestLdIr;
var
  C: TCore;
begin
  C := Fresh;
  SegPair(C, 2, 3, $0040);
  C.WrW($030040, $CAFE);
  Step1(C, [AsmWord('Z21_ssN0_dddd', 2, 5, -1, -1, -1, 0, -1, -1, -1)]);
  Check('ld rd,@rs', C.Rw(5) = $CAFE, Hex16(C.Rw(5)));
  C.Free;

  C := Fresh;
  SegPair(C, 6, 3, $0100);
  C.SetRw(4, $4242);
  Step1(C, [AsmWord('Z2F_ddN0_ssss', 4, 6, -1, -1, -1, 0, -1, -1, -1)]);
  Check('ld @rd,rs', C.RdW($030100) = $4242, Hex16(C.RdW($030100)));
  C.Free;
end;

procedure TestLdDa;
var
  C: TCore;
begin
  C := Fresh;
  C.WrW($030040, $1235);
  Step1(C, [AsmWord('Z61_0000_dddd_addr', -1, 4, -1, -1, -1, 0, -1, -1, -1), $0340]);
  Check('ld rd,addr', C.Rw(4) = $1235, Hex16(C.Rw(4)));
  C.Free;

  C := Fresh;
  C.WrW($030140, $7777);
  Step1(C, [AsmWord('Z61_0000_dddd_addr', -1, 4, -1, -1, -1, 0, -1, -1, -1), $8340, $0140]);
  Check('ld rd,addr long', C.Rw(4) = $7777, Hex16(C.Rw(4)));
  C.Free;

  C := Fresh;
  C.SetRw(3, $0F0F);
  Step1(C, [AsmWord('Z6F_0000_ssss_addr', 3, -1, -1, -1, -1, 0, -1, -1, -1), $0320]);
  Check('ld addr,rs', C.RdW($030020) = $0F0F, Hex16(C.RdW($030020)));
  C.Free;
end;

procedure TestLdX;
var
  C: TCore;
begin
  C := Fresh;
  C.SetRw(3, $0010);
  C.WrW($030040, $600D);
  Step1(C, [AsmWord('Z61_ssN0_dddd_addr', 3, 4, -1, -1, -1, 0, -1, -1, -1), $0330]);
  Check('ld rd,addr(rs)', C.Rw(4) = $600D, Hex16(C.Rw(4)));
  C.Free;
end;

procedure TestLdRx;
var
  C: TCore;
begin
  C := Fresh;
  SegPair(C, 2, 3, $0020);
  C.SetRw(5, $0008);
  C.WrW($030028, $BEEF);
  Step1(C, [AsmWord('Z71_ssN0_dddd_0000_xxxx_0000_0000', 2, 4, -1, -1, 5, 0, -1, -1, -1),
            $0500, $0000, $0000]);
  Check('ld rd,rs(rx)', C.Rw(4) = $BEEF, Hex16(C.Rw(4)));
  C.Free;
end;

procedure TestLdIdx16;
var
  C: TCore;
begin
  C := Fresh;
  SegPair(C, 2, 3, $0050);
  C.WrW($030060, $3210);
  Step1(C, [AsmWord('Z31_ssN0_dddd_imm16', 2, 4, -1, -1, -1, 0, -1, -1, -1), $0010]);
  Check('ld rd,rs(idx16)', C.Rw(4) = $3210, Hex16(C.Rw(4)));
  C.Free;
end;

procedure TestLdlLdm;
var
  C: TCore;
begin
  C := Fresh;
  SegPair(C, 2, 3, $0040);
  C.WrL($030040, $12345678);
  Step1(C, [AsmWord('Z14_ssN0_dddd', 2, 6, -1, -1, -1, 0, -1, -1, -1)]);
  Check('ldl rrd,@rs', C.Rl(6) = $12345678, IntToHex(C.Rl(6), 8));
  C.Free;

  C := Fresh;
  SegPair(C, 2, 3, $0040);
  C.WrW($030040, 11);
  C.WrW($030042, 22);
  C.WrW($030044, 33);
  Step1(C, [AsmWord('Z1C_ssN0_0001_0000_dddd_0000_nmin1', 2, 4, 2, -1, -1, 0, -1, -1, -1),
            $0402]);
  Check('ldm rd,@rs,n',
        (C.Rw(4) = 11) and (C.Rw(5) = 22) and (C.Rw(6) = 33),
        IntToHex(C.Rw(4), 4) + ',' + IntToHex(C.Rw(5), 4) + ',' +
        IntToHex(C.Rw(6), 4));
  C.Free;
end;

procedure TestLda;
var
  C: TCore;
begin
  C := Fresh;
  Step1(C, [AsmWord('Z76_0000_dddd_addr', -1, 6, -1, -1, -1, 0, -1, -1, -1), $0342]);
  Check('lda prd,addr', C.AddrFromReg(6) = $030042,
        IntToHex(C.AddrFromReg(6), 6));
  C.Free;
end;

procedure TestEx;
var
  C: TCore;
begin
  C := Fresh;
  C.SetRw(2, $1111);
  C.SetRw(3, $2222);
  Step1(C, [AsmWord('ZAD_ssss_dddd', 2, 3, -1, -1, -1, 0, -1, -1, -1)]);
  Check('ex rd,rs', (C.Rw(2) = $2222) and (C.Rw(3) = $1111),
        Hex16(C.Rw(2)) + ',' + Hex16(C.Rw(3)));
  C.Free;
end;

procedure TestPushPop;
var
  C: TCore;
begin
  C := Fresh;
  SegPair(C, 14, 1, $0100);
  C.SetRw(3, $ABCD);
  Step1(C, [AsmWord('Z93_ddN0_ssss', 3, 14, -1, -1, -1, 0, -1, -1, -1)]);
  Check('push offset', C.Rw(15) = $00FE, Hex16(C.Rw(15)));
  Check('push value', C.RdW($0100FE) = $ABCD, Hex16(C.RdW($0100FE)));
  C.Free;

  C := Fresh;
  SegPair(C, 14, 1, $00FE);
  C.WrW($0100FE, $ABCD);
  Step1(C, [AsmWord('Z97_ssN0_dddd', 14, 3, -1, -1, -1, 0, -1, -1, -1)]);
  Check('pop value', C.Rw(3) = $ABCD, Hex16(C.Rw(3)));
  Check('pop offset', C.Rw(15) = $0100, Hex16(C.Rw(15)));
  C.Free;
end;

procedure TestBits;
var
  C: TCore;
begin
  C := Fresh;
  C.SetRw(2, $1000);
  Step1(C, [AsmWord('ZA7_dddd_imm4', -1, 2, 12, -1, -1, 0, -1, -1, -1)]);
  Check('bit rd,imm4 set', (C.Fcw and F_Z) = 0, Hex16(C.Fcw));
  C.Free;

  C := Fresh;
  C.SetRw(2, $0FFF);
  Step1(C, [AsmWord('ZA7_dddd_imm4', -1, 2, 12, -1, -1, 0, -1, -1, -1)]);
  Check('bit rd,imm4 clear', (C.Fcw and F_Z) <> 0, Hex16(C.Fcw));
  C.Free;

  C := Fresh;
  Step1(C, [AsmWord('ZA5_dddd_imm4', -1, 2, 5, -1, -1, 0, -1, -1, -1)]);
  Check('set rd,imm4', C.Rw(2) = $0020, Hex16(C.Rw(2)));
  Step1(C, [AsmWord('ZA3_dddd_imm4', -1, 2, 5, -1, -1, 0, -1, -1, -1)]);
  Check('res rd,imm4', C.Rw(2) = 0, Hex16(C.Rw(2)));
  C.Free;

  C := Fresh;
  C.SetRw(3, 7);
  C.SetRw(2, $0080);
  Step1(C, [AsmWord('Z27_0000_ssss_0000_dddd_0000_0000', 3, 2, -1, -1, -1, 0, -1, -1, -1), $0200]);
  Check('bit rd,rs', (C.Fcw and F_Z) = 0, Hex16(C.Fcw));
  C.Free;
end;

procedure TestMultDiv;
var
  C: TCore;
begin
  C := Fresh;
  C.SetRl(6, 100);
  C.SetRw(3, 1000);
  Step1(C, [AsmWord('Z99_ssss_dddd', 3, 6, -1, -1, -1, 0, -1, -1, -1)]);
  Check('mult rrd,rs', C.Rl(6) = 100000, IntToHex(C.Rl(6), 8));
  C.Free;

  C := Fresh;
  C.SetRl(6, 100);
  C.SetRw(3, 7);
  Step1(C, [AsmWord('Z9B_ssss_dddd', 3, 6, -1, -1, -1, 0, -1, -1, -1)]);
  Check('div quotient', C.Rw(7) = 14, Hex16(C.Rw(7)));
  Check('div remainder', C.Rw(6) = 2, Hex16(C.Rw(6)));
  C.Free;
end;

procedure TestShifts;
var
  C: TCore;
begin
  C := Fresh;
  C.SetRw(2, $0001);
  Step1(C, [AsmWord('ZB3_dddd_0001_imm8', -1, 2, -1, -1, -1, 0, -1, -1, -1), $0001]);
  Check('sll rd,1', C.Rw(2) = $0002, Hex16(C.Rw(2)));
  C.Free;

  C := Fresh;
  C.SetRw(2, $8000);
  Step1(C, [AsmWord('ZB3_dddd_0001_imm8', -1, 2, -1, -1, -1, 0, -1, -1, -1), $FFFF]);
  Check('srl rd,1', C.Rw(2) = $4000, Hex16(C.Rw(2)));
  Check('srl C out (LSB)', (C.Fcw and F_C) = 0, Hex16(C.Fcw));
  C.Free;

  C := Fresh;
  C.SetRw(2, $8000);
  Step1(C, [AsmWord('ZB3_dddd_1001_imm8', -1, 2, -1, -1, -1, 0, -1, -1, -1), $FFFF]);
  Check('sra rd,1', C.Rw(2) = $C000, Hex16(C.Rw(2)));
  C.Free;

  C := Fresh;
  C.SetRw(2, $0003);
  Step1(C, [AsmWord('ZB3_dddd_1001_imm8', -1, 2, -1, -1, -1, 0, -1, -1, -1), $0002]);
  Check('sla rd,2', C.Rw(2) = $000C, Hex16(C.Rw(2)));
  C.Free;

  C := Fresh;
  C.SetRl(2, $00000001);
  Step1(C, [AsmWord('ZB3_dddd_1101_imm8', -1, 2, -1, -1, -1, 0, -1, -1, -1), $0004]);
  Check('slal rr,4', C.Rl(2) = $00000010, IntToHex(C.Rl(2), 8));
  C.Free;

  C := Fresh;
  C.SetRb(2, $80);
  Step1(C, [AsmWord('ZB2_dddd_1001_imm8', -1, 2, -1, -1, -1, 0, -1, -1, -1), $00FF]);
  Check('srab rbd,1', C.Rb(2) = $C0, Hex16(C.Rb(2)));
  C.Free;
end;

procedure TestShiftDyn;
var
  C: TCore;
begin
  C := Fresh;
  C.SetRw(2, $8000);
  C.SetRw(3, 1);
  Step1(C, [AsmWord('ZB3_dddd_1011_0000_ssss_0000_0000', 3, 2, -1, -1, -1, 0, -1, -1, -1),
            $0300]);
  Check('sda rd,rs', C.Rw(2) = $0000, Hex16(C.Rw(2)));
  Check('sda C', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  C.Free;

  C := Fresh;
  C.SetRw(2, $4000);
  C.SetRw(3, $FFFF);
  Step1(C, [AsmWord('ZB3_dddd_1011_0000_ssss_0000_0000', 3, 2, -1, -1, -1, 0, -1, -1, -1),
            $0300]);
  Check('sda negative', C.Rw(2) = $2000, Hex16(C.Rw(2)));
  C.Free;
end;

procedure TestRotates;
var
  C: TCore;
begin
  C := Fresh;
  C.SetRw(2, $8001);
  Step1(C, [AsmWord('ZB3_dddd_00I0', -1, 2, 0, -1, -1, 0, -1, -1, -1)]);
  Check('rl rd,1', C.Rw(2) = $0003, Hex16(C.Rw(2)));
  Check('rl C', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  C.Free;

  C := Fresh;
  C.SetRw(2, $0003);
  Step1(C, [AsmWord('ZB3_dddd_11I0', -1, 2, 0, -1, -1, 0, -1, -1, -1)]);
  Check('rrc rd,1', C.Rw(2) = $0001, Hex16(C.Rw(2)));
  Check('rrc C', (C.Fcw and F_C) <> 0, Hex16(C.Fcw));
  C.Free;
end;

procedure TestRldbRrdb;
var
  C: TCore;
begin
  C := Fresh;
  C.SetRb(1, $12);
  C.SetRb(2, $34);
  Step1(C, [AsmWord('ZBE_aaaa_bbbb', -1, -1, -1, -1, -1, 0, 1, -1, 2)]);
  Check('rldb a', C.Rb(1) = $24, Hex16(C.Rb(1)));
  Check('rldb b', C.Rb(2) = $31, Hex16(C.Rb(2)));
  C.Free;

  C := Fresh;
  C.SetRb(1, $12);
  C.SetRb(2, $34);
  Step1(C, [AsmWord('ZBC_aaaa_bbbb', -1, -1, -1, -1, -1, 0, 1, -1, 2)]);
  Check('rrdb a', C.Rb(1) = $41, Hex16(C.Rb(1)));
  Check('rrdb b', C.Rb(2) = $32, Hex16(C.Rb(2)));
  C.Free;
end;

procedure TestJr;
var
  C: TCore;
begin
  C := Fresh;
  Load(C, [AsmWord('ZE_cccc_dsp8', -1, -1, -1, 8, -1, 0, -1, -1, -1, 4), 0, 0, 0]);
  C.Pc := 0;
  Step(C);
  Check('jr taken', C.Pc = 10, IntToHex(C.Pc, 4));
  C.Free;

  C := Fresh;
  Load(C, [AsmWord('ZE_cccc_dsp8', -1, -1, -1, 0, -1, 0, -1, -1, -1, 4), 0, 0, 0]);
  C.Pc := 0;
  Step(C);
  Check('jr not taken', C.Pc = 2, IntToHex(C.Pc, 4));
  C.Free;
end;

procedure TestDjnz;
var
  C: TCore;
begin
  C := Fresh;
  C.SetRw(2, 2);
  Load(C, [$8D07, $8D07,
           AsmWord('ZF_dddd_1dsp7', -1, 2, -1, -1, -1, 0, -1, -1, -1, 2), 0, 0]);
  C.Pc := 4;
  Step(C);
  Check('djnz taken', C.Pc = 2, IntToHex(C.Pc, 4));
  Check('djnz dec', C.Rw(2) = 1, Hex16(C.Rw(2)));
  C.Free;
end;

procedure TestJpCallRet;
var
  C: TCore;
begin
  C := Fresh;
  Step1(C, [AsmWord('Z5E_0000_cccc_addr', -1, -1, -1, 8, -1, 0, -1, -1, -1, 0),
            $0080]);
  Check('jp cc,addr', C.Pc = $80, IntToHex(C.Pc, 4));
  C.Free;

  C := Fresh;
  SegPair(C, 14, 1, $0100);
  Load(C, [AsmWord('Z5F_0000_0000_addr', -1, -1, -1, -1, -1, 0, -1, -1, -1, 0),
           $0040, $8D07, $8D07]);
  C.Pc := 0;
  Step(C);
  Check('call pushes pc', C.RdW($0100FE) = 4, Hex16(C.RdW($0100FE)));
  Check('call target', C.Pc = $40, IntToHex(C.Pc, 4));
  Load(C, [AsmWord('Z9E_0000_cccc', -1, -1, -1, 8, -1, 0, -1, -1, -1, 0)], $40);
  Step(C);
  Check('ret', C.Pc = 4, IntToHex(C.Pc, 4));
  C.Free;
end;

procedure TestCalr;
var
  C: TCore;
begin
  C := Fresh;
  SegPair(C, 14, 1, $0100);
  Load(C, [$D000 or $804, $8D07, $8D07]);
  C.Pc := 0;
  Step(C);
  Check('calr forward', C.Pc = (2 + $1000 - 8) and $FFFF, IntToHex(C.Pc, 4));
  Check('calr pushed', C.RdW($0100FE) = 2, Hex16(C.RdW($0100FE)));
  C.Free;
end;

procedure FillTable(C: TCore);
var
  I: Integer;
begin
  for I := 0 to $FF do
    C.Mem^[$030000 + I] := (I + 1) and $FF;
end;

procedure TestBlockLdi;
var
  C: TCore;
begin
  C := Fresh;
  SegPair(C, 10, 3, $0100);
  SegPair(C, 12, 3, $0200);
  C.SetRw(3, 1);
  C.WrW($030100, $7777);
  Step1(C, [AsmWord('ZBB_ssN0_0001_0000_rrrr_ddN0_x000', 10, -1, -1, -1, -1, 0, -1, -1, -1, 0),
            (3 shl 8) or (12 shl 4) or 8]);
  Check('ldi move', C.RdW($030200) = $7777, Hex16(C.RdW($030200)));
  Check('ldi count', C.Rw(3) = 0, Hex16(C.Rw(3)));
  Check('ldi V', (C.Fcw and F_PV) <> 0, Hex16(C.Fcw));
  Check('ldi src advance', C.Rw(11) = $0102, Hex16(C.Rw(11)));
  Check('ldi dst advance', C.Rw(13) = $0202, Hex16(C.Rw(13)));
  C.Free;
end;

procedure TestBlockLdir;
var
  C: TCore;
  I: Integer;
begin
  C := Fresh;
  SegPair(C, 10, 3, $0100);
  SegPair(C, 12, 3, $0200);
  C.SetRw(3, 3);
  for I := 0 to 2 do
    C.WrW($030100 + 2 * I, $A000 + I);
  Load(C, [AsmWord('ZBB_ssN0_0001_0000_rrrr_ddN0_x000', 10, -1, -1, -1, -1, 0, -1, -1, -1, 0),
           (3 shl 8) or (12 shl 4) or 0]);
  C.Pc := 0;
  for I := 1 to 3 do
    Step(C);
  Check('ldir moved', C.RdW($030204) = $A002, Hex16(C.RdW($030204)));
  Check('ldir count', C.Rw(3) = 0, Hex16(C.Rw(3)));
  C.Free;
end;

procedure TestBlockCp;
var
  C: TCore;
begin
  C := Fresh;
  SegPair(C, 10, 3, $0100);
  C.SetRw(3, 3);
  C.SetRw(4, $33);
  C.WrW($030100, $11);
  C.WrW($030102, $22);
  C.WrW($030104, $33);
  Load(C, [AsmWord('ZBB_ssN0_0100_0000_rrrr_dddd_cccc', 10, -1, -1, -1, -1, 0, -1, -1, -1, 0),
           (3 shl 8) or (4 shl 4) or 6]);
  C.Pc := 0;
  Step(C);
  Step(C);
  Step(C);
  Check('cpir stops at match', C.Rw(3) = 0, Hex16(C.Rw(3)));
  Check('cpir Z', (C.Fcw and F_Z) <> 0, Hex16(C.Fcw));
  Check('cpir V', (C.Fcw and F_PV) <> 0, Hex16(C.Fcw));
  C.Free;
end;

procedure TestTranslateTrib;
var
  C: TCore;
begin
  C := Fresh;
  SegPair(C, 10, 3, $0100);
  SegPair(C, 12, 3, $0000);
  FillTable(C);
  C.WrB($030100, $40);
  C.SetRw(3, 1);
  Step1(C, [AsmWord('ZB8_ddN0_0000_0000_rrrr_ssN0_0000', -1, 10, -1, -1, -1, 0, -1, -1, -1, 0),
            (3 shl 8) or (12 shl 4) or 0]);
  Check('trib translated', C.RdB($030100) = $41, Hex16(C.RdB($030100)));
  Check('trib RH1', C.Rb(1) = $41, Hex16(C.Rb(1)));
  Check('trib count', C.Rw(3) = 0, Hex16(C.Rw(3)));
  Check('trib V', (C.Fcw and F_PV) <> 0, Hex16(C.Fcw));
  Check('trib string advance', C.Rw(11) = $0101, Hex16(C.Rw(11)));
  C.Free;
end;

procedure TestTranslateTrirb;
var
  C: TCore;
  I: Integer;
  AllOk: Boolean;
begin
  C := Fresh;
  SegPair(C, 10, 3, $0100);
  SegPair(C, 12, 3, $0000);
  FillTable(C);
  for I := 0 to 3 do
    C.WrB($030100 + I, $40 + I);
  C.SetRw(3, 4);
  Load(C, [AsmWord('ZB8_ddN0_0100_0000_rrrr_ssN0_0000', -1, 10, -1, -1, -1, 0, -1, -1, -1, 0),
           (3 shl 8) or (12 shl 4) or 0]);
  C.Pc := 0;
  for I := 1 to 4 do
    Step(C);
  AllOk := True;
  for I := 0 to 3 do
    if C.RdB($030100 + I) <> ($41 + I) then
      AllOk := False;
  Check('trirb translated all', AllOk, '');
  Check('trirb RH1 = last', C.Rb(1) = $44, Hex16(C.Rb(1)));
  Check('trirb count', C.Rw(3) = 0, Hex16(C.Rw(3)));
  C.Free;
end;

procedure TestTranslateTrdb;
var
  C: TCore;
begin
  C := Fresh;
  SegPair(C, 10, 3, $0104);
  SegPair(C, 12, 3, $0000);
  FillTable(C);
  C.WrB($030104, $50);
  C.SetRw(3, 1);
  Step1(C, [AsmWord('ZB8_ddN0_1000_0000_rrrr_ssN0_0000', -1, 10, -1, -1, -1, 0, -1, -1, -1, 0),
            (3 shl 8) or (12 shl 4) or 0]);
  Check('trdb translated', C.RdB($030104) = $51, Hex16(C.RdB($030104)));
  Check('trdb string down', C.Rw(11) = $0103, Hex16(C.Rw(11)));
  C.Free;
end;

procedure TestTranslateTrtib;
var
  C: TCore;
begin
  C := Fresh;
  SegPair(C, 10, 3, $0100);
  SegPair(C, 12, 3, $0000);
  C.Mem^[$030000 + $40] := 0;
  C.Mem^[$030000 + $41] := $99;
  C.WrB($030100, $40);
  C.SetRw(3, 1);
  C.Fcw := C.Fcw and not F_Z;
  Step1(C, [AsmWord('ZB8_ddN0_0010_0000_rrrr_ssN0_0000', -1, 10, -1, -1, -1, 0, -1, -1, -1, 0),
            (3 shl 8) or (12 shl 4) or 0]);
  Check('trtib no writeback', C.RdB($030100) = $40, Hex16(C.RdB($030100)));
  Check('trtib Z set on zero xlt', (C.Fcw and F_Z) <> 0, Hex16(C.Fcw));
  Check('trtib RH1', C.Rb(1) = 0, Hex16(C.Rb(1)));
  C.WrB($030101, $41);
  C.SetRw(3, 1);
  Step1(C, [AsmWord('ZB8_ddN0_0010_0000_rrrr_ssN0_0000', -1, 10, -1, -1, -1, 0, -1, -1, -1, 0),
            (3 shl 8) or (12 shl 4) or 0]);
  Check('trtib Z cleared on nonzero xlt', (C.Fcw and F_Z) = 0, Hex16(C.Fcw));
  Check('trtib RH1 nonzero', C.Rb(1) = $99, Hex16(C.Rb(1)));
  C.Free;
end;

procedure TestTranslateTrtirb;
var
  C: TCore;
begin
  C := Fresh;
  SegPair(C, 10, 3, $0100);
  SegPair(C, 12, 3, $0000);
  C.Mem^[$030000 + $40] := 0;
  C.Mem^[$030000 + $41] := $99;
  C.WrB($030100, $40);
  C.WrB($030101, $41);
  C.WrB($030102, $41);
  C.SetRw(3, 5);
  Load(C, [AsmWord('ZB8_ddN0_0110_0000_rrrr_ssN0_1110', -1, 10, -1, -1, -1, 0, -1, -1, -1, 0),
           (3 shl 8) or (12 shl 4) or $E]);
  C.Pc := 0;
  Step(C);
  Check('trtirb repeats on zero xlt', C.Pc = 0, IntToHex(C.Pc, 4));
  Check('trtirb count 4', C.Rw(3) = 4, Hex16(C.Rw(3)));
  Step(C);
  Check('trtirb stops on nonzero xlt', C.Pc = 4, IntToHex(C.Pc, 4));
  Check('trtirb count 3', C.Rw(3) = 3, Hex16(C.Rw(3)));
  Check('trtirb Z clear', (C.Fcw and F_Z) = 0, Hex16(C.Fcw));
  Check('trtirb V clear (count remains)', (C.Fcw and F_PV) = 0, Hex16(C.Fcw));
  C.Free;
end;

procedure TestTranslateTrtdb;
var
  C: TCore;
begin
  C := Fresh;
  SegPair(C, 10, 3, $0104);
  SegPair(C, 12, 3, $0000);
  C.Mem^[$030000 + $40] := $99;
  C.WrB($030104, $40);
  C.SetRw(3, 1);
  Step1(C, [AsmWord('ZB8_ddN0_1010_0000_rrrr_ssN0_0000', -1, 10, -1, -1, -1, 0, -1, -1, -1, 0),
            (3 shl 8) or (12 shl 4) or 0]);
  Check('trtdb no writeback', C.RdB($030104) = $40, Hex16(C.RdB($030104)));
  Check('trtdb RH1', C.Rb(1) = $99, Hex16(C.Rb(1)));
  Check('trtdb string down', C.Rw(11) = $0103, Hex16(C.Rw(11)));
  C.Free;
end;

procedure TestTcc;
var
  C: TCore;
begin
  C := Fresh;
  C.Fcw := C.Fcw or F_C;
  Step1(C, [AsmWord('ZAF_dddd_cccc', -1, 4, -1, 7, -1, 0, -1, -1, -1, 0)]);
  Check('tcc true', C.Rw(4) = 1, Hex16(C.Rw(4)));
  C.Free;

  C := Fresh;
  C.Fcw := C.Fcw and not F_C;
  Step1(C, [AsmWord('ZAF_dddd_cccc', -1, 4, -1, 7, -1, 0, -1, -1, -1, 0)]);
  Check('tcc false', C.Rw(4) = 0, Hex16(C.Rw(4)));
  C.Free;
end;

procedure TestFlagOps;
var
  C: TCore;
  BaseFcw: Word;
begin
  BaseFcw := F_SEG or F_SN;
  C := Fresh;
  Step1(C, [AsmWord('Z8D_imm4_0001', -1, -1, $C, -1, -1, 0, -1, -1, -1, 0)]);
  Check('setflg', (C.Fcw and (F_C or F_Z)) = (F_C or F_Z), Hex16(C.Fcw));
  Step1(C, [AsmWord('Z8D_imm4_0011', -1, -1, $C, -1, -1, 0, -1, -1, -1, 0)]);
  Check('resflg', (C.Fcw and (F_C or F_Z)) = 0, Hex16(C.Fcw));
  C.Free;

  C := Fresh;
  Step1(C, [AsmWord('Z8D_imm4_0101', -1, -1, 2, -1, -1, 0, -1, -1, -1, 0)]);
  Check('comflg', ((C.Fcw and F_S) <> 0) <> ((BaseFcw and F_S) <> 0),
        Hex16(C.Fcw));
  C.Free;
end;

procedure TestLdctl;
var
  C: TCore;
begin
  C := Fresh;
  Step1(C, [AsmWord('Z7D_dddd_0ccc', -1, 4, -1, 2, -1, 0, -1, -1, -1, 0)]);
  Check('ldctl read FCW', C.Rw(4) = C.Fcw,
        'rw4=' + IntToHex(C.Rw(4), 4) + ' fcw=' + IntToHex(C.Fcw, 4));
  C.Free;

  C := Fresh;
  C.SetRb(2, 0);
  Step1(C, [AsmWord('Z8C_dddd_0001', -1, 2, -1, -1, -1, 0, -1, -1, -1, 0)]);
  Check('ldctlb read', C.Rb(2) = (C.Fcw and $FC) and $FF,
        Hex16(C.Rb(2)));
  C.Free;
end;

procedure TestLdps;
var
  C: TCore;
begin
  C := Fresh;
  SegPair(C, 2, 3, $0040);
  C.WrW($030040, $0000);
  C.WrW($030042, $C0C0);
  C.WrL($030044, $00000060);
  Load(C, [AsmWord('Z39_ssN0_0000', 2, -1, -1, -1, -1, 0, -1, -1, -1, 0)]);
  C.Pc := 0;
  Step(C);
  Check('ldps pc', C.Pc = $60, IntToHex(C.Pc, 4));
  C.Free;
end;

procedure TestLdmFrame;
var
  C: TCore;
  I: Integer;
  SavedOk, GotOk: Boolean;
begin
  C := Fresh;
  C.ChangeFcw(F_SEG);
  for I := 0 to 15 do
    C.SetRw(I, $1100 + I);
  SegPair(C, 12, 0, $1000);
  Step1(C, [AsmWord('Z1C_ddN0_1001_0000_ssss_0000_nmin1', 0, 12, -1, -1, -1, 0, -1, -1, -1, 0),
            15]);
  SavedOk := True;
  for I := 0 to 15 do
  begin
    if I = 12 then
    begin
      if C.RdW($1000 + 2 * 12) <> 0 then SavedOk := False;
    end
    else if I = 13 then
    begin
      if C.RdW($1000 + 2 * 13) <> $1000 then SavedOk := False;
    end
    else if C.RdW($1000 + 2 * I) <> ($1100 + I) then
      SavedOk := False;
  end;
  Check('ldm store wrote r0-r15 to memory', SavedOk, '');
  Check('ldm store left the base pair alone (no post-inc)',
        (C.Rw(12) = 0) and (C.Rw(13) = $1000),
        Hex16(C.Rw(12)) + ' ' + Hex16(C.Rw(13)));

  for I := 0 to 15 do
    C.SetRw(I, 0);
  SegPair(C, 12, 0, $1000);
  Load(C, [AsmWord('Z1C_ssN0_0001_0000_dddd_0000_nmin1', 12, 0, 2, -1, -1, 0, -1, -1, -1, 0),
           15], $40);
  C.Pc := $40;
  Step(C);
  GotOk := True;
  for I := 0 to 15 do
  begin
    if I = 12 then
    begin
      if C.Rw(12) <> 0 then GotOk := False;
    end
    else if I = 13 then
    begin
      if C.Rw(13) <> $1000 then GotOk := False;
    end
    else if C.Rw(I) <> ($1100 + I) then
      GotOk := False;
  end;
  Check('ldm load restored r0-r15 from memory', GotOk, '');
  Check('ldm load left the base pair alone (no post-inc)',
        (C.Rw(12) = 0) and (C.Rw(13) = $1000),
        Hex16(C.Rw(12)) + ' ' + Hex16(C.Rw(13)));
  C.Free;
end;

procedure TestCoverage;
var
  Op: LongWord;
  Unknown: string;
begin
  Unknown := '';
  for Op := 0 to $FFFF do
    if (OpMnem[Op] <> 0) and (not IsPorted(TMnem(OpMnem[Op]))) then
      Unknown := Unknown + IntToHex(Op, 4) + ' ';
  Check('coverage', Unknown = '', Unknown);
end;

function RunConformance: Integer;
begin
  PassCount := 0;
  FailCount := 0;
  TestAluReg;
  TestAluImm;
  TestLogic;
  TestAluIr;
  TestAluMemImm;
  TestIncDec;
  TestNegComClr;
  TestTestTset;
  TestLd;
  TestLdIr;
  TestLdDa;
  TestLdX;
  TestLdRx;
  TestLdIdx16;
  TestLdlLdm;
  TestLda;
  TestEx;
  TestPushPop;
  TestBits;
  TestMultDiv;
  TestShifts;
  TestShiftDyn;
  TestRotates;
  TestRldbRrdb;
  TestJr;
  TestDjnz;
  TestJpCallRet;
  TestCalr;
  TestBlockLdi;
  TestBlockLdir;
  TestBlockCp;
  TestTranslateTrib;
  TestTranslateTrirb;
  TestTranslateTrdb;
  TestTranslateTrtib;
  TestTranslateTrtirb;
  TestTranslateTrtdb;
  TestTcc;
  TestFlagOps;
  TestLdctl;
  TestLdps;
  TestLdmFrame;
  TestCoverage;
  WriteLn('conformance: ', PassCount, ' pass, ', FailCount,
    ' fail, 0 skipped  (M1 subset; gate: 129 pass, identical to Python @ 0c58b81)');
  if FailCount > 0 then
    Result := 1
  else
    Result := 0;
end;

end.

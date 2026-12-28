{$mode objfpc}{$H+}{$B+}
unit C900P.Cpu.Ops;

{ Z8001 instruction implementations (spec 01 section 5; ports
  c900/cpu/z8001_impl.py). Handlers take (C, Op, FormIdx); FormIdx is
  the 1-based index into K.Forms. Families not yet ported raise
  EMachineError via the dispatcher's default arm.
}

interface

uses
  C900P.Cpu.K;

type
  { Operand size: byte, word or long. }
  TSize = (szB, szW, szL);

  { The words of the instruction read so far, opcode first. N counts them.
    Handlers use this because a register number can sit in the second word
    as well as the first. }
  TWords = record
    W: array[0..7] of Word;
    N: Integer;
  end;

{ Small helpers for reading a layout record; exported for the tests. }
function HasTrail(const F: TFormRec; K: TTrailKind): Boolean;
function TrailImm(const F: TFormRec): TTrailKind;
procedure FetchWords(C: TCore; const F: TFormRec; var Words: TWords);
function NibOf(const Words: TWords; Pos: Integer): Byte;
procedure FormOf(FormIdx: Word; var F: TFormRec);

{ One handler per instruction family. Each is entered with the PC just past
  the opcode word and fetches any further words itself. Op is the opcode
  word, FormIdx says which operand layout it uses. The suffix gives the
  size: B for byte, L for long, none for word. }
procedure OpAddb(C: TCore; Op: Word; FormIdx: Word);
procedure OpAdd(C: TCore; Op: Word; FormIdx: Word);
procedure OpAddl(C: TCore; Op: Word; FormIdx: Word);
procedure OpAdcb(C: TCore; Op: Word; FormIdx: Word);
procedure OpAdc(C: TCore; Op: Word; FormIdx: Word);
procedure OpSubb(C: TCore; Op: Word; FormIdx: Word);
procedure OpSub(C: TCore; Op: Word; FormIdx: Word);
procedure OpSubl(C: TCore; Op: Word; FormIdx: Word);
procedure OpSbcb(C: TCore; Op: Word; FormIdx: Word);
procedure OpSbc(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpb(C: TCore; Op: Word; FormIdx: Word);
procedure OpCp(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpl(C: TCore; Op: Word; FormIdx: Word);
procedure OpAndb(C: TCore; Op: Word; FormIdx: Word);
procedure OpAnd(C: TCore; Op: Word; FormIdx: Word);
procedure OpOrb(C: TCore; Op: Word; FormIdx: Word);
procedure OpOr(C: TCore; Op: Word; FormIdx: Word);
procedure OpXorb(C: TCore; Op: Word; FormIdx: Word);
procedure OpXor(C: TCore; Op: Word; FormIdx: Word);
procedure OpIncb(C: TCore; Op: Word; FormIdx: Word);
procedure OpInc(C: TCore; Op: Word; FormIdx: Word);
procedure OpDecb(C: TCore; Op: Word; FormIdx: Word);
procedure OpDec(C: TCore; Op: Word; FormIdx: Word);
procedure OpBitb(C: TCore; Op: Word; FormIdx: Word);
procedure OpBit(C: TCore; Op: Word; FormIdx: Word);
procedure OpResb(C: TCore; Op: Word; FormIdx: Word);
procedure OpRes(C: TCore; Op: Word; FormIdx: Word);
procedure OpSetb(C: TCore; Op: Word; FormIdx: Word);
procedure OpSet(C: TCore; Op: Word; FormIdx: Word);
procedure OpNegb(C: TCore; Op: Word; FormIdx: Word);
procedure OpNeg(C: TCore; Op: Word; FormIdx: Word);
procedure OpComb(C: TCore; Op: Word; FormIdx: Word);
procedure OpCom(C: TCore; Op: Word; FormIdx: Word);
procedure OpClrb(C: TCore; Op: Word; FormIdx: Word);
procedure OpClr(C: TCore; Op: Word; FormIdx: Word);
procedure OpTestb(C: TCore; Op: Word; FormIdx: Word);
procedure OpTest(C: TCore; Op: Word; FormIdx: Word);
procedure OpTestl(C: TCore; Op: Word; FormIdx: Word);
procedure OpTsetb(C: TCore; Op: Word; FormIdx: Word);
procedure OpTset(C: TCore; Op: Word; FormIdx: Word);
procedure OpLdb(C: TCore; Op: Word; FormIdx: Word);
procedure OpLd(C: TCore; Op: Word; FormIdx: Word);
procedure OpLdl(C: TCore; Op: Word; FormIdx: Word);
procedure OpLdk(C: TCore; Op: Word; FormIdx: Word);
procedure OpLdar(C: TCore; Op: Word; FormIdx: Word);
procedure OpLdr(C: TCore; Op: Word; FormIdx: Word);
procedure OpLdrb(C: TCore; Op: Word; FormIdx: Word);
procedure OpLdrl(C: TCore; Op: Word; FormIdx: Word);
procedure OpLda(C: TCore; Op: Word; FormIdx: Word);
procedure OpLdm(C: TCore; Op: Word; FormIdx: Word);
procedure OpEx(C: TCore; Op: Word; FormIdx: Word);
procedure OpExb(C: TCore; Op: Word; FormIdx: Word);
procedure OpPush(C: TCore; Op: Word; FormIdx: Word);
procedure OpPushl(C: TCore; Op: Word; FormIdx: Word);
procedure OpPop(C: TCore; Op: Word; FormIdx: Word);
procedure OpPopl(C: TCore; Op: Word; FormIdx: Word);
procedure OpMult(C: TCore; Op: Word; FormIdx: Word);
procedure OpMultl(C: TCore; Op: Word; FormIdx: Word);
procedure OpDiv(C: TCore; Op: Word; FormIdx: Word);
procedure OpDivl(C: TCore; Op: Word; FormIdx: Word);
procedure OpSllb(C: TCore; Op: Word; FormIdx: Word);
procedure OpSlab(C: TCore; Op: Word; FormIdx: Word);
procedure OpSll(C: TCore; Op: Word; FormIdx: Word);
procedure OpSla(C: TCore; Op: Word; FormIdx: Word);
procedure OpSlll(C: TCore; Op: Word; FormIdx: Word);
procedure OpSlal(C: TCore; Op: Word; FormIdx: Word);
procedure OpSdab(C: TCore; Op: Word; FormIdx: Word);
procedure OpSdlb(C: TCore; Op: Word; FormIdx: Word);
procedure OpSda(C: TCore; Op: Word; FormIdx: Word);
procedure OpSdl(C: TCore; Op: Word; FormIdx: Word);
procedure OpSdal(C: TCore; Op: Word; FormIdx: Word);
procedure OpSdll(C: TCore; Op: Word; FormIdx: Word);
procedure OpRlb(C: TCore; Op: Word; FormIdx: Word);
procedure OpRl(C: TCore; Op: Word; FormIdx: Word);
procedure OpRlcb(C: TCore; Op: Word; FormIdx: Word);
procedure OpRlc(C: TCore; Op: Word; FormIdx: Word);
procedure OpRrb(C: TCore; Op: Word; FormIdx: Word);
procedure OpRr(C: TCore; Op: Word; FormIdx: Word);
procedure OpRrcb(C: TCore; Op: Word; FormIdx: Word);
procedure OpRrc(C: TCore; Op: Word; FormIdx: Word);
procedure OpRldb(C: TCore; Op: Word; FormIdx: Word);
procedure OpRrdb(C: TCore; Op: Word; FormIdx: Word);
procedure OpJr(C: TCore; Op: Word; FormIdx: Word);
procedure OpDjnz(C: TCore; Op: Word; FormIdx: Word);
procedure OpDbjnz(C: TCore; Op: Word; FormIdx: Word);
procedure OpCalr(C: TCore; Op: Word; FormIdx: Word);
procedure OpJp(C: TCore; Op: Word; FormIdx: Word);
procedure OpCall(C: TCore; Op: Word; FormIdx: Word);
procedure OpRet(C: TCore; Op: Word; FormIdx: Word);
procedure OpIret(C: TCore; Op: Word; FormIdx: Word);
procedure OpHalt(C: TCore; Op: Word; FormIdx: Word);
procedure OpNop(C: TCore; Op: Word; FormIdx: Word);
procedure OpSc(C: TCore; Op: Word; FormIdx: Word);
procedure OpBpt(C: TCore; Op: Word; FormIdx: Word);
procedure OpLdi(C: TCore; Op: Word; FormIdx: Word);
procedure OpLdir(C: TCore; Op: Word; FormIdx: Word);
procedure OpLdd(C: TCore; Op: Word; FormIdx: Word);
procedure OpLddr(C: TCore; Op: Word; FormIdx: Word);
procedure OpLdib(C: TCore; Op: Word; FormIdx: Word);
procedure OpLdirb(C: TCore; Op: Word; FormIdx: Word);
procedure OpLddb(C: TCore; Op: Word; FormIdx: Word);
procedure OpLddrb(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpi(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpir(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpd(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpdr(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpib(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpirb(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpdb(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpdrb(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpsi(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpsir(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpsd(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpsdr(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpsib(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpsirb(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpsdb(C: TCore; Op: Word; FormIdx: Word);
procedure OpCpsdrb(C: TCore; Op: Word; FormIdx: Word);
procedure OpTrib(C: TCore; Op: Word; FormIdx: Word);
procedure OpTrirb(C: TCore; Op: Word; FormIdx: Word);
procedure OpTrdb(C: TCore; Op: Word; FormIdx: Word);
procedure OpTrdrb(C: TCore; Op: Word; FormIdx: Word);
procedure OpTrtib(C: TCore; Op: Word; FormIdx: Word);
procedure OpTrtirb(C: TCore; Op: Word; FormIdx: Word);
procedure OpTrtdb(C: TCore; Op: Word; FormIdx: Word);
procedure OpTrtdrb(C: TCore; Op: Word; FormIdx: Word);
procedure OpTcc(C: TCore; Op: Word; FormIdx: Word);
procedure OpTccb(C: TCore; Op: Word; FormIdx: Word);
procedure OpSetflg(C: TCore; Op: Word; FormIdx: Word);
procedure OpResflg(C: TCore; Op: Word; FormIdx: Word);
procedure OpComflg(C: TCore; Op: Word; FormIdx: Word);
procedure OpLdctl(C: TCore; Op: Word; FormIdx: Word);
procedure OpLdctlb(C: TCore; Op: Word; FormIdx: Word);
procedure OpLdps(C: TCore; Op: Word; FormIdx: Word);
procedure OpExt(C: TCore; Op: Word; FormIdx: Word);
procedure OpMset(C: TCore; Op: Word; FormIdx: Word);
procedure OpMres(C: TCore; Op: Word; FormIdx: Word);
procedure OpMbit(C: TCore; Op: Word; FormIdx: Word);
procedure OpMreq(C: TCore; Op: Word; FormIdx: Word);
procedure OpDi(C: TCore; Op: Word; FormIdx: Word);
procedure OpEi(C: TCore; Op: Word; FormIdx: Word);
procedure OpExtsb(C: TCore; Op: Word; FormIdx: Word);
procedure OpExts(C: TCore; Op: Word; FormIdx: Word);
procedure OpExtsl(C: TCore; Op: Word; FormIdx: Word);
procedure OpDab(C: TCore; Op: Word; FormIdx: Word);
procedure OpIn(C: TCore; Op: Word; FormIdx: Word);
procedure OpInb(C: TCore; Op: Word; FormIdx: Word);
procedure OpOut(C: TCore; Op: Word; FormIdx: Word);
procedure OpOutb(C: TCore; Op: Word; FormIdx: Word);
procedure OpSin(C: TCore; Op: Word; FormIdx: Word);
procedure OpSinb(C: TCore; Op: Word; FormIdx: Word);
procedure OpSout(C: TCore; Op: Word; FormIdx: Word);
procedure OpSoutb(C: TCore; Op: Word; FormIdx: Word);
procedure OpBlockIo(C: TCore; Op: Word; FormIdx: Word; IsIn: Boolean;
  Sz: TSize; Special, Down: Boolean);

implementation

type
  PFormRec = ^TFormRec;
  { Selects the operation inside the shared routines (Alu, BitOp, the
    shifts and rotates), so that each family needs only a one-line handler. }
  TOpKind = (okAdd, okAdc, okSub, okSbc, okCp, okAnd, okOr, okXor, okBit, okRes, okSet, okSll, okSrl, okSla, okSra, okSda, okSdl, okRl, okRlc, okRr, okRrc);
  { what the handlers need to know about a form's name; worked out once at
    start-up, because searching the text for every instruction is slow }
  { The ft... tags mean "the layout's name contains this text", the fe...
    tags "the name is exactly this", and ftByteBlock marks byte-sized block
    instructions. The names carry the binary digits of the instruction's
    fixed fields, so a tag such as ft1001 amounts to testing one of those
    fields. }
  TFormTag = (ft0000Ssss, ft0100, ft0110, ft1000, ft1001, ft1010, ft1100, ft1110, ftImm16, ftImm32, ftImm4, ftSsss,
    feZ0cDdn00001Imm8, feZ0dDdn00001Imm16, feZ7900000000Addr, feZcDdddImm8,
    ftByteBlock);

const
  { The text or name behind each tag. InitFormTags at the end of the unit
    applies them. }
  TagText: array[Low(TFormTag)..ftSsss] of string[16] = (
    '0000_ssss', '_0100_', '_0110_', '_1000_', '_1001_', '_1010_', '_1100_', '_1110_', 'imm16', 'imm32', 'imm4', 'ssss');
  TagName: array[feZ0cDdn00001Imm8..feZcDdddImm8] of string[56] = (
    'Z0C_ddN0_0001_imm8', 'Z0D_ddN0_0001_imm16', 'Z79_0000_0000_addr', 'ZC_dddd_imm8');

var
  { indexed by FormIdx (1-based); 0 = reserved opcodes }
  FormTags: array[0..High(Forms) + 1] of set of TFormTag;

{ True if the instruction is followed by an operand of kind K. }
function HasTrail(const F: TFormRec; K: TTrailKind): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to F.TrailCount - 1 do
    if F.Trail[I] = K then
      Exit(True);
end;

{ The size of the instruction's immediate operand, or trNone if it has
  none. }
function TrailImm(const F: TFormRec): TTrailKind;
var
  I: Integer;
begin
  Result := trNone;
  for I := 0 to F.TrailCount - 1 do
    if (F.Trail[I] = trImm8) or (F.Trail[I] = trImm16) or (F.Trail[I] = trImm32) then
      Exit(F.Trail[I]);
end;

const
  { Width of each operand size, as a mask, in bits, and as a "this is a
    byte" flag. }
  SizeMask: array[TSize] of LongWord = ($FF, $FFFF, $FFFFFFFF);
  SizeBits: array[TSize] of Integer = (8, 16, 32);
  SizeByte: array[TSize] of Boolean = (True, False, False);

{ Look up a layout by its 1-based index. }
procedure FormOf(FormIdx: Word; var F: TFormRec);
begin
  F := Forms[FormIdx - 1];
end;

{ Fetch as many further words as are needed to reach every register field
  of the layout. }
procedure FetchWords(C: TCore; const F: TFormRec; var Words: TWords);
var
  Need: Integer;
begin
  Need := F.MaxNib div 4;
  while Words.N <= Need do
  begin
    Words.W[Words.N] := C.FetchW;
    Inc(Words.N);
  end;
end;

{ Digit number Pos of the instruction, counting hex digits from the start
  of the first word. }
function NibOf(const Words: TWords; Pos: Integer): Byte;
begin
  Result := (Words.W[Pos div 4] shr (4 * (3 - Pos mod 4))) and 15;
end;

{ Memory and register access at a size chosen at run time. }
function RdSz(C: TCore; Sz: TSize; Addr: LongWord): LongWord;
begin
  case Sz of
    szB: Result := C.RdB(Addr);
    szW: Result := C.RdW(Addr);
  else Result := C.RdL(Addr);
  end;
end;

procedure WrSz(C: TCore; Sz: TSize; Addr: LongWord; V: LongWord);
begin
  case Sz of
    szB: C.WrB(Addr, V);
    szW: C.WrW(Addr, V);
  else C.WrL(Addr, V);
  end;
end;

function Greg(C: TCore; Sz: TSize; N: Integer): LongWord;
begin
  case Sz of
    szB: Result := C.Rb(N);
    szW: Result := C.Rw(N);
  else Result := C.Rl(N);
  end;
end;

procedure Sreg(C: TCore; Sz: TSize; N: Integer; V: LongWord);
begin
  case Sz of
    szB: C.SetRb(N, V);
    szW: C.SetRw(N, V);
  else C.SetRl(N, V);
  end;
end;

{ Resolve a two-operand ALU/LD source per the plan. }
{ A layout with a trailing operand gets its source from the instruction or
  from an address in it; otherwise the source is a register or what a
  register points at. When the source is in memory, MemAddr and IsMem
  report where, which EX needs in order to write back. }
function SrcValue(C: TCore; const F: TFormRec; var Words: TWords; Sz: TSize;
  out MemAddr: LongWord; out IsMem: Boolean): LongWord;
var
  I: Integer;
  Reg: Byte;
  Addr: LongWord;
begin
  FetchWords(C, F, Words);
  MemAddr := 0;
  IsMem := False;
  if F.HasImmTok or (F.TrailCount > 0) then
  begin
    for I := 0 to F.TrailCount - 1 do
      case F.Trail[I] of
        trImm8:
          begin
            { A byte immediate fills a whole word, with the byte repeated
              in both halves. Take the low one. }
            Result := C.FetchW and $FF;
            Exit;
          end;
        trImm16:
          begin
            Result := C.FetchW;
            Exit;
          end;
        trImm32:
          begin
            Result := (LongWord(C.FetchW) shl 16) or C.FetchW;
            Exit;
          end;
        trAddr:
          begin
            Addr := C.FetchAddr;
            { A non-zero register field alongside an address means "indexed
              by that register". }
            if F.HasS and F.SIsN then
            begin
              Reg := NibOf(Words, F.SPos);
              Addr := TCore.AddrAdd(Addr, C.Rw(Reg));
            end;
            Result := RdSz(C, Sz, Addr);
            MemAddr := Addr;
            IsMem := True;
            Exit;
          end;
      end;
  end;
  Reg := NibOf(Words, F.SPos);
  { A non-zero field with no address means the register points at the
    operand. }
  if F.SIsN then
  begin
    Addr := C.AddrFromReg(Reg);
    Result := RdSz(C, Sz, Addr);
    MemAddr := Addr;
    IsMem := True;
  end
  else
    Result := Greg(C, Sz, Reg);
end;

{ MAME CPB/CPW/CPL: CLR_CZSV, set ZS, borrow-C, overflow-V. }
{ Compare: the flags of D - V, with no result kept. Unlike KSub it leaves
  DA and H alone even for bytes, because compares do not affect them. }
procedure KCp(C: TCore; D, V, Mask: LongWord; Bits: Integer);
var
  R: Int64;
  Res: LongWord;
begin
  R := Int64(D) - Int64(V);
  Res := LongWord(R) and Mask;
  C.Fcw := C.Fcw and not (F_C or F_Z or F_S or F_PV);
  C.Zs(Res, Bits, Mask);
  if R < 0 then
    C.Fcw := C.Fcw or F_C;
  if ((D xor V) and (D xor Res) and (LongWord(1) shl (Bits - 1))) <> 0 then
    C.Fcw := C.Fcw or F_PV;
end;

{ ADD, ADC, SUB, SBC, CP, AND, OR and XOR at every size. Nearly all of them
  take "register, source" and share the code at the end. The compares have
  extra layouts that put an immediate against memory, and those are dealt
  with first. }
procedure Alu(C: TCore; Op: Word; FormIdx: Word; Base: TOpKind; Sz: TSize);
var
  F: PFormRec;
  Words: TWords;
  Mask: LongWord;
  Bits: Integer;
  ByteOp: Boolean;
  Addr, D, Src, Res: LongWord;
  Dst: Byte;
  IsMem: Boolean;
  SField, DField: Boolean;
begin
  F := @Forms[FormIdx - 1];
  Mask := SizeMask[Sz];
  Bits := SizeBits[Sz];
  ByteOp := SizeByte[Sz];
  { Compare involving an address in the instruction. }
  if (Base = okCp) and (HasTrail(F^, trAddr)) then
  begin
    Words.W[0] := Op; Words.N := 1;
    FetchWords(C, F^, Words);
    Addr := C.FetchAddr;
    if F^.SIsN then
      Addr := TCore.AddrAdd(Addr, C.Rw(NibOf(Words, F^.SPos)))
    else if F^.DIsN then
      Addr := TCore.AddrAdd(Addr, C.Rw(NibOf(Words, F^.DPos)));
    if (F^.TrailCount > 0) and
       (TrailImm(F^) in [trImm8, trImm16]) then
    begin
      { The immediate follows the address: compare memory against it. }
      Src := C.FetchW;
      if TrailImm(F^) = trImm8 then
        Src := Src and $FF;
      D := RdSz(C, Sz, Addr);
    end
    else
    begin
      { No immediate: compare a register against memory. }
      D := Greg(C, Sz, NibOf(Words, F^.DPos));
      Src := RdSz(C, Sz, Addr);
    end;
    KCp(C, D, Src, Mask, Bits);
    Exit;
  end;
  if not F^.HasD then
  begin
    { direct-address cp form: cpb addr,imm8 / cp addr,imm16 (no d field) }
    Words.W[0] := Op; Words.N := 1;
    FetchWords(C, F^, Words);
    Addr := C.FetchAddr;
    if TrailImm(F^) = trImm8 then
      Src := C.FetchW and $FF
    else
      Src := C.FetchW;
    D := RdSz(C, Sz, Addr);
    KCp(C, D, Src, Mask, Bits);
    Exit;
  end;
  { The ordinary two-operand case: destination register, any source. }
  Words.W[0] := Op; Words.N := 1;
  Src := SrcValue(C, F^, Words, Sz, Addr, IsMem);
  Dst := NibOf(Words, F^.DPos);
  D := Greg(C, Sz, Dst);
  { ADC and SBC feed the carry flag back in as a 1. }
  if Base = okAdc then
  begin
    if (C.Fcw and F_C) <> 0 then
      Res := C.KAdd(D, Src, Mask, Bits, ByteOp, 1)
    else
      Res := C.KAdd(D, Src, Mask, Bits, ByteOp, 0);
  end
  else if Base = okSbc then
  begin
    if (C.Fcw and F_C) <> 0 then
      Res := C.KSub(D, Src, Mask, Bits, ByteOp, 1)
    else
      Res := C.KSub(D, Src, Mask, Bits, ByteOp, 0);
  end
  else if Base = okCp then
  begin
    KCp(C, D, Src, Mask, Bits);
    Exit;
  end
  else if Base = okAdd then
    Res := C.KAdd(D, Src, Mask, Bits, ByteOp)
  else if Base = okSub then
    Res := C.KSub(D, Src, Mask, Bits, ByteOp)
  else if Base = okAnd then
    Res := C.KLogic(D and Src, Mask, Bits, ByteOp)
  else if Base = okOr then
    Res := C.KLogic(D or Src, Mask, Bits, ByteOp)
  else
    Res := C.KLogic(D xor Src, Mask, Bits, ByteOp);
  Sreg(C, Sz, Dst, Res);
end;

{ The handlers. Each names its operation and size. }
procedure OpAddb(C: TCore; Op: Word; FormIdx: Word); begin Alu(C, Op, FormIdx, okAdd, szB); end;
procedure OpAdd(C: TCore; Op: Word; FormIdx: Word); begin Alu(C, Op, FormIdx, okAdd, szW); end;
procedure OpAddl(C: TCore; Op: Word; FormIdx: Word); begin Alu(C, Op, FormIdx, okAdd, szL); end;
procedure OpAdcb(C: TCore; Op: Word; FormIdx: Word); begin Alu(C, Op, FormIdx, okAdc, szB); end;
procedure OpAdc(C: TCore; Op: Word; FormIdx: Word); begin Alu(C, Op, FormIdx, okAdc, szW); end;
procedure OpSubb(C: TCore; Op: Word; FormIdx: Word); begin Alu(C, Op, FormIdx, okSub, szB); end;
procedure OpSub(C: TCore; Op: Word; FormIdx: Word); begin Alu(C, Op, FormIdx, okSub, szW); end;
procedure OpSubl(C: TCore; Op: Word; FormIdx: Word); begin Alu(C, Op, FormIdx, okSub, szL); end;
procedure OpSbcb(C: TCore; Op: Word; FormIdx: Word); begin Alu(C, Op, FormIdx, okSbc, szB); end;
procedure OpSbc(C: TCore; Op: Word; FormIdx: Word); begin Alu(C, Op, FormIdx, okSbc, szW); end;
procedure OpAndb(C: TCore; Op: Word; FormIdx: Word); begin Alu(C, Op, FormIdx, okAnd, szB); end;
procedure OpAnd(C: TCore; Op: Word; FormIdx: Word); begin Alu(C, Op, FormIdx, okAnd, szW); end;
procedure OpOrb(C: TCore; Op: Word; FormIdx: Word); begin Alu(C, Op, FormIdx, okOr, szB); end;
procedure OpOr(C: TCore; Op: Word; FormIdx: Word); begin Alu(C, Op, FormIdx, okOr, szW); end;
procedure OpXorb(C: TCore; Op: Word; FormIdx: Word); begin Alu(C, Op, FormIdx, okXor, szB); end;
procedure OpXor(C: TCore; Op: Word; FormIdx: Word); begin Alu(C, Op, FormIdx, okXor, szW); end;

{ CPB has one more layout, a register-addressed byte against an immediate,
  which the general code does not cover. }
procedure OpCpb(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  Reg: Byte;
begin
  F := @Forms[FormIdx - 1];
  if feZ0cDdn00001Imm8 in FormTags[FormIdx] then
  begin
    Reg := (Op shr 4) and 15;
    KCp(C, C.RdB(C.AddrFromReg(Reg)), C.FetchW and $FF, $FF, 8);
  end
  else
    Alu(C, Op, FormIdx, okCp, szB);
end;

{ As OpCpb, for words. }
procedure OpCp(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  Reg: Byte;
begin
  F := @Forms[FormIdx - 1];
  if feZ0dDdn00001Imm16 in FormTags[FormIdx] then
  begin
    Reg := (Op shr 4) and 15;
    KCp(C, C.RdW(C.AddrFromReg(Reg)), C.FetchW, $FFFF, 16);
  end
  else
    Alu(C, Op, FormIdx, okCp, szW);
end;

procedure OpCpl(C: TCore; Op: Word; FormIdx: Word); begin Alu(C, Op, FormIdx, okCp, szL); end;

{ inc/dec: reg in NIB2, count-1 in NIB3; memory forms via addr/@rd. }
procedure IncDec(C: TCore; Op: Word; FormIdx: Word; Sz: TSize; Up: Boolean);
var
  F: PFormRec;
  Words: TWords;
  Mask: LongWord;
  Bits: Integer;
  Reg: Byte;
  Cnt: LongWord;
  Addr, V, Res: LongWord;
begin
  F := @Forms[FormIdx - 1];
  Mask := SizeMask[Sz];
  Bits := SizeBits[Sz];
  { The digit holds the count less one, so INC and DEC can step by 1 to 16. }
  Reg := (Op shr 4) and 15;
  Cnt := (Op and 15) + 1;
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  { Operand at an address, optionally indexed. }
  if HasTrail(F^, trAddr) then
  begin
    Addr := C.FetchAddr;
    if F^.SIsN then
      Addr := TCore.AddrAdd(Addr, C.Rw(NibOf(Words, F^.SPos)))
    else if F^.DIsN then
      Addr := TCore.AddrAdd(Addr, C.Rw(NibOf(Words, F^.DPos)));
    V := RdSz(C, Sz, Addr);
    if Up then
      Res := C.KInc(V, Cnt, Mask, Bits)
    else
      Res := C.KDec(V, Cnt, Mask, Bits);
    WrSz(C, Sz, Addr, Res);
  end
  { Operand that a register points at. }
  else if F^.DIsN then
  begin
    Addr := C.AddrFromReg(Reg);
    V := RdSz(C, Sz, Addr);
    if Up then
      Res := C.KInc(V, Cnt, Mask, Bits)
    else
      Res := C.KDec(V, Cnt, Mask, Bits);
    WrSz(C, Sz, Addr, Res);
  end
  else
  begin
    { Operand in a register. }
    V := Greg(C, Sz, Reg);
    if Up then
      Res := C.KInc(V, Cnt, Mask, Bits)
    else
      Res := C.KDec(V, Cnt, Mask, Bits);
    Sreg(C, Sz, Reg, Res);
  end;
end;

procedure OpIncb(C: TCore; Op: Word; FormIdx: Word); begin IncDec(C, Op, FormIdx, szB, True); end;
procedure OpInc(C: TCore; Op: Word; FormIdx: Word); begin IncDec(C, Op, FormIdx, szW, True); end;
procedure OpDecb(C: TCore; Op: Word; FormIdx: Word); begin IncDec(C, Op, FormIdx, szB, False); end;
procedure OpDec(C: TCore; Op: Word; FormIdx: Word); begin IncDec(C, Op, FormIdx, szW, False); end;

{ bit/res/set: LSB bit numbering (MAME GET_BIT: 1 shl (op and 15)) }
{ BIT tests a bit into the Z flag, RES clears it and SET sets it. The bit
  number is either in the instruction (static) or in a register (dynamic).
  Bit 0 is the least significant. }
procedure BitOp(C: TCore; Op: Word; FormIdx: Word; Base: TOpKind; Sz: TSize);
var
  F: PFormRec;
  Words: TWords;
  Mask: LongWord;
  Bit: LongWord;
  Bm: LongWord;
  Dst: Byte;
  Addr, V, R: LongWord;
  IsReg: Boolean;
begin
  F := @Forms[FormIdx - 1];
  Mask := SizeMask[Sz];
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  { Static: the bit number is the last digit of the opcode, and the operand
    may be in memory. }
  if (HasTrail(F^, trAddr)) or
     ((ftImm4 in FormTags[FormIdx]) and (not (ftSsss in FormTags[FormIdx])) and
      (not (ft0000Ssss in FormTags[FormIdx]))) then
  begin
    if HasTrail(F^, trAddr) then
    begin
      Bit := Op and 15;
      Addr := C.FetchAddr;
      if F^.SIsN then
        Addr := TCore.AddrAdd(Addr, C.Rw(NibOf(Words, F^.SPos)))
      else if F^.DIsN then
        Addr := TCore.AddrAdd(Addr, C.Rw((Op shr 4) and 15));
      V := RdSz(C, Sz, Addr);
      IsReg := False;
    end
    else if F^.DIsN then
    begin
      Bit := Op and 15;
      Dst := (Op shr 4) and 15;
      Addr := C.AddrFromReg(Dst);
      V := RdSz(C, Sz, Addr);
      IsReg := False;
    end
    else
    begin
      Bit := Op and 15;
      Dst := (Op shr 4) and 15;
      V := Greg(C, Sz, Dst);
      IsReg := True;
    end;
    Bm := LongWord(1) shl Bit;
  end
  else
  begin
    { Dynamic: the bit number comes from a register, and the operand is
      always a register. }
    Bit := C.Rw(NibOf(Words, F^.SPos)) and 15;
    Dst := NibOf(Words, F^.DPos);
    V := Greg(C, Sz, Dst);
    Bm := LongWord(1) shl Bit;
    IsReg := True;
  end;
  if Base = okBit then
  begin
    { BIT only sets Z: 1 if the bit was clear. The operand is unchanged. }
    C.Fcw := C.Fcw and not F_Z;
    if (V and Bm) = 0 then
      C.Fcw := C.Fcw or F_Z;
  end
  else
  begin
    { RES and SET write the changed operand back where it came from. }
    if Base = okRes then
      R := V and not Bm
    else
      R := V or Bm;
    if IsReg then
      Sreg(C, Sz, Dst, R)
    else
      WrSz(C, Sz, Addr, R);
  end;
end;

procedure OpBitb(C: TCore; Op: Word; FormIdx: Word); begin BitOp(C, Op, FormIdx, okBit, szB); end;
procedure OpBit(C: TCore; Op: Word; FormIdx: Word); begin BitOp(C, Op, FormIdx, okBit, szW); end;
procedure OpResb(C: TCore; Op: Word; FormIdx: Word); begin BitOp(C, Op, FormIdx, okRes, szB); end;
procedure OpRes(C: TCore; Op: Word; FormIdx: Word); begin BitOp(C, Op, FormIdx, okRes, szW); end;
procedure OpSetb(C: TCore; Op: Word; FormIdx: Word); begin BitOp(C, Op, FormIdx, okSet, szB); end;
procedure OpSet(C: TCore; Op: Word; FormIdx: Word); begin BitOp(C, Op, FormIdx, okSet, szW); end;

{ memory-destination ops: com/neg/clr/test/tset, register or memory dst }
{ Kernel picks the operation; the numbers are explained at the case below.
  All of them read the operand first, even CLR, so CLR of a memory location
  does a read cycle as well as a write. }
procedure MemDst(C: TCore; Op: Word; FormIdx: Word; Sz: TSize; Kernel: Integer);
var
  F: PFormRec;
  Words: TWords;
  Dst: Byte;
  Addr, V, R: LongWord;
begin
  F := @Forms[FormIdx - 1];
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  { No register field at all: a plain address. }
  if not F^.HasD then
  begin
    Addr := C.FetchAddr;
    V := RdSz(C, Sz, Addr);
  end
  else
  begin
    Dst := NibOf(Words, F^.DPos);
    { The operand is a register. }
    if (not F^.DIsN) and (F^.TrailCount = 0) then
    begin
      V := Greg(C, Sz, Dst);
      Addr := 0;
    end
    { An address indexed by a register. }
    else if F^.DIsN and (F^.TrailCount > 0) then
    begin
      Addr := TCore.AddrAdd(C.FetchAddr, C.Rw(Dst));
      V := RdSz(C, Sz, Addr);
    end
    { A register points at the operand. }
    else if F^.DIsN then
    begin
      Addr := C.AddrFromReg(Dst);
      V := RdSz(C, Sz, Addr);
    end
    { Remaining layouts: an address, perhaps with the index in the source
      field. }
    else
    begin
      Addr := C.FetchAddr;
      if F^.SIsN then
        Addr := TCore.AddrAdd(Addr, C.Rw(NibOf(Words, F^.SPos)));
      V := RdSz(C, Sz, Addr);
    end;
  end;
  case Kernel of
    0: R := C.KLogic(not V and SizeMask[Sz], SizeMask[Sz], SizeBits[Sz], SizeByte[Sz]); { com }
    1: R := C.KNeg(V, SizeMask[Sz], SizeBits[Sz]);                                     { neg }
    2: R := 0;                                                                          { clr }
    3: begin C.KTest(V, SizeMask[Sz], SizeBits[Sz], SizeByte[Sz]); R := $FFFFFFFF; end; { test (no writeback) }
    4: begin                                                                            { tset }
      { TSET copies the top bit to S and then fills the operand with ones.
        It is the Z8001's lock primitive. }
      C.Fcw := C.Fcw and not F_S;
      if (V and (LongWord(1) shl (SizeBits[Sz] - 1))) <> 0 then
        C.Fcw := C.Fcw or F_S;
      R := SizeMask[Sz];
    end;
  else
    raise EMachineError.Create('MemDst: bad kernel');
  end;
  { Everything but TEST stores its result back where the operand was. }
  if Kernel <> 3 then
  begin
    if F^.HasD and (not F^.DIsN) and (F^.TrailCount = 0) then
      Sreg(C, Sz, NibOf(Words, F^.DPos), R)
    else
      WrSz(C, Sz, Addr, R);
  end;
end;

procedure OpComb(C: TCore; Op: Word; FormIdx: Word); begin MemDst(C, Op, FormIdx, szB, 0); end;
procedure OpCom(C: TCore; Op: Word; FormIdx: Word); begin MemDst(C, Op, FormIdx, szW, 0); end;
procedure OpNegb(C: TCore; Op: Word; FormIdx: Word); begin MemDst(C, Op, FormIdx, szB, 1); end;
procedure OpNeg(C: TCore; Op: Word; FormIdx: Word); begin MemDst(C, Op, FormIdx, szW, 1); end;
procedure OpClrb(C: TCore; Op: Word; FormIdx: Word); begin MemDst(C, Op, FormIdx, szB, 2); end;
procedure OpClr(C: TCore; Op: Word; FormIdx: Word); begin MemDst(C, Op, FormIdx, szW, 2); end;
procedure OpTestb(C: TCore; Op: Word; FormIdx: Word); begin MemDst(C, Op, FormIdx, szB, 3); end;
procedure OpTest(C: TCore; Op: Word; FormIdx: Word); begin MemDst(C, Op, FormIdx, szW, 3); end;
procedure OpTestl(C: TCore; Op: Word; FormIdx: Word); begin MemDst(C, Op, FormIdx, szL, 3); end;
procedure OpTsetb(C: TCore; Op: Word; FormIdx: Word); begin MemDst(C, Op, FormIdx, szB, 4); end;
procedure OpTset(C: TCore; Op: Word; FormIdx: Word); begin MemDst(C, Op, FormIdx, szW, 4); end;

{ ================================================================ LD }

{ LD in every addressing mode and size. The layout decides what happens;
  the branches below each handle one group of layouts and return. LD
  affects no flags. }
procedure Ld(C: TCore; Op: Word; FormIdx: Word; Sz: TSize);
var
  F: PFormRec;
  Words: TWords;
  Addr, Val, Index: LongWord;
  Reg, Base: Byte;
  I: Integer;
begin
  F := @Forms[FormIdx - 1];
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  { The one-word form LDB Rbd,#imm, with the byte in the low half of the
    opcode. }
  if feZcDdddImm8 in FormTags[FormIdx] then
  begin
    C.SetRb(NibOf(Words, F^.DPos), Op and $FF);
    Exit;
  end;
  { One trailing operand that is an immediate. It is either a value to load
    or a displacement to add to a base register. }
  if F^.TrailCount = 1 then
    case F^.Trail[0] of
      trImm8, trImm16, trImm32:
        begin
          if F^.HasD and F^.DIsN and F^.HasS then
          begin
            { store rd(idx16),rs : value from s, addr = pair(d) + idx16 }
            Index := C.FetchW;
            Addr := TCore.AddrAdd(C.AddrFromReg(NibOf(Words, F^.DPos)), Index);
            WrSz(C, Sz, Addr, Greg(C, Sz, NibOf(Words, F^.SPos)));
            Exit;
          end;
          if F^.HasD and F^.DIsN then
          begin
            { ld @rd,imm : store immediate to pair memory }
            case F^.Trail[0] of
              trImm32: Val := (LongWord(C.FetchW) shl 16) or C.FetchW;
              trImm8: Val := C.FetchW and $FF;
            else Val := C.FetchW;
            end;
            WrSz(C, Sz, C.AddrFromReg(NibOf(Words, F^.DPos)), Val);
            Exit;
          end;
          if F^.HasS and F^.SIsN then
          begin
            { rd,rs(idx16) }
            Base := NibOf(Words, F^.SPos);
            Index := C.FetchW;
            Reg := NibOf(Words, F^.DPos);
            Sreg(C, Sz, Reg,
                 RdSz(C, Sz, TCore.AddrAdd(C.AddrFromReg(Base), Index)));
            Exit;
          end;
          { rd,imm }
          case F^.Trail[0] of
            trImm32: Val := (LongWord(C.FetchW) shl 16) or C.FetchW;
            trImm8: Val := C.FetchW and $FF;
          else Val := C.FetchW;
          end;
          Sreg(C, Sz, NibOf(Words, F^.DPos), Val);
          Exit;
        end;
    end;
  { Layouts with an address in the instruction. }
  if HasTrail(F^, trAddr) then
  begin
    Addr := C.FetchAddr;
    if F^.DIsN then
    begin
      { store X: addr(rd) }
      Addr := TCore.AddrAdd(Addr, C.Rw(NibOf(Words, F^.DPos)));
      if (F^.TrailCount > 1) and
         (TrailImm(F^) in [trImm8, trImm16]) then
      begin
        Val := C.FetchW;
        if TrailImm(F^) = trImm8 then
          Val := Val and $FF;
      end
      else
        Val := Greg(C, Sz, NibOf(Words, F^.SPos));
      WrSz(C, Sz, Addr, Val);
      Exit;
    end;
    if (F^.TrailCount > 1) and
       (TrailImm(F^) in [trImm8, trImm16]) then
    begin
      { store DA: addr,imm }
      Val := C.FetchW;
      if TrailImm(F^) = trImm8 then
        Val := Val and $FF;
      WrSz(C, Sz, Addr, Val);
      Exit;
    end;
    if F^.SIsN then
    begin
      { load X: addr(rs) }
      Addr := TCore.AddrAdd(Addr, C.Rw(NibOf(Words, F^.SPos)));
      Sreg(C, Sz, NibOf(Words, F^.DPos), RdSz(C, Sz, Addr));
      Exit;
    end;
    if (not F^.HasD) and F^.HasS then
    begin
      { store DA: addr,rs }
      WrSz(C, Sz, Addr, Greg(C, Sz, NibOf(Words, F^.SPos)));
      Exit;
    end;
    { load DA: rd,addr }
    Sreg(C, Sz, NibOf(Words, F^.DPos), RdSz(C, Sz, Addr));
    Exit;
  end;
  if F^.HasXxxx then
  begin
    { register-indexed: index reg in word2 NIB1 }
    Index := C.Rw(NibOf(Words, 5));
    if F^.SIsN then
    begin
      Base := NibOf(Words, F^.SPos);
      Sreg(C, Sz, NibOf(Words, F^.DPos),
           RdSz(C, Sz, TCore.AddrAdd(C.AddrFromReg(Base), Index)));
    end
    else
    begin
      Base := NibOf(Words, F^.DPos);
      WrSz(C, Sz, TCore.AddrAdd(C.AddrFromReg(Base), Index),
           Greg(C, Sz, NibOf(Words, F^.SPos)));
    end;
    Exit;
  end;
  { no trailing operand: reg/IR forms }
  if F^.DIsN then
  begin
    WrSz(C, Sz, C.AddrFromReg(NibOf(Words, F^.DPos)),
         Greg(C, Sz, NibOf(Words, F^.SPos)));
  end
  else if F^.SIsN then
    Sreg(C, Sz, NibOf(Words, F^.DPos),
         RdSz(C, Sz, C.AddrFromReg(NibOf(Words, F^.SPos))))
  else
    Sreg(C, Sz, NibOf(Words, F^.DPos), Greg(C, Sz, NibOf(Words, F^.SPos)));
end;

procedure OpLdb(C: TCore; Op: Word; FormIdx: Word); begin Ld(C, Op, FormIdx, szB); end;
procedure OpLd(C: TCore; Op: Word; FormIdx: Word); begin Ld(C, Op, FormIdx, szW); end;
procedure OpLdl(C: TCore; Op: Word; FormIdx: Word); begin Ld(C, Op, FormIdx, szL); end;

{ LDK: load a constant from 0 to 15 into a word register. }
procedure OpLdk(C: TCore; Op: Word; FormIdx: Word);
begin
  C.SetRw((Op shr 4) and 15, Op and 15);
end;

{ LDAR: load the address PC + displacement. The displacement counts from
  the end of the instruction. }
procedure OpLdar(C: TCore; Op: Word; FormIdx: Word);
var
  Dsp: Integer;
begin
  Dsp := SmallInt(C.FetchW);
  C.AddrToReg(Op and 15, TCore.AddrAdd(C.Pc, LongWord(Dsp)));
end;

{ LDR loads or stores relative to the PC. A layout with a source register
  field (ssss) is the store direction. }
procedure OpLdr(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  A: LongWord;
begin
  F := @Forms[FormIdx - 1];
  { The displacement counts from the end of the instruction. This line
    relies on the compiler calling FetchW, which moves the PC, before it
    reads C.Pc. }
  A := TCore.AddrAdd(C.Pc, LongWord(SmallInt(C.FetchW)));
  if ftSsss in FormTags[FormIdx] then
    C.WrW(A, C.Rw(Op and 15))
  else
    C.SetRw(Op and 15, C.RdW(A));
end;

procedure OpLdrb(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  A: LongWord;
begin
  F := @Forms[FormIdx - 1];
  A := TCore.AddrAdd(C.Pc, LongWord(SmallInt(C.FetchW)));
  if ftSsss in FormTags[FormIdx] then
    C.WrB(A, C.Rb(Op and 15))
  else
    C.SetRb(Op and 15, C.RdB(A));
end;

procedure OpLdrl(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  A: LongWord;
begin
  F := @Forms[FormIdx - 1];
  A := TCore.AddrAdd(C.Pc, LongWord(SmallInt(C.FetchW)));
  if ftSsss in FormTags[FormIdx] then
    C.WrL(A, C.Rl(Op and 15))
  else
    C.SetRl(Op and 15, C.RdL(A));
end;

{ LDA: compute an address and put it in a register (a pair in segmented
  mode) without touching memory. Three layouts: base plus displacement,
  base plus index register, and a plain or indexed address. }
procedure OpLda(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  Words: TWords;
  Dst, Src, Base: Byte;
  IdxReg: Byte;
  Addr: LongWord;
  Temp: Word;
begin
  F := @Forms[FormIdx - 1];
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  Dst := NibOf(Words, F^.DPos);
  if ftImm16 in FormTags[FormIdx] then
  begin
    Src := NibOf(Words, F^.SPos);
    if C.SegMode then
      C.SetRl(Dst, C.Rl(Src))
    else
      C.SetRw(Dst, C.Rw(Src));
    C.AddToAddrReg(Dst, LongWord(SmallInt(C.FetchW)));
  end
  else if F^.HasXxxx then
  begin
    Src := NibOf(Words, F^.SPos);
    IdxReg := NibOf(Words, 5);
    if C.SegMode then
      C.SetRl(Dst, C.Rl(Src))
    else
      C.SetRw(Dst, C.Rw(Src));
    C.AddToAddrReg(Dst, C.Rw(IdxReg));
  end
  else if HasTrail(F^, trAddr) then
  begin
    Addr := C.FetchAddr;
    Base := 0;
    Temp := 0;
    if F^.SIsN then
    begin
      Base := NibOf(Words, F^.SPos);
      { The index is read before the destination is written, in case they
        are the same register. }
      Temp := C.Rw(Base);
    end;
    C.AddrToReg(Dst, Addr);
    if F^.SIsN then
      C.AddToAddrReg(Dst, Temp);
  end
  else
    raise EMachineError.Create('lda form ' + F^.Handler);
end;

{ LDM: load or store up to 16 consecutive word registers. The second word
  holds the first register's number and the count less one. SubOp 1 loads
  from memory, 9 stores to it. }
procedure OpLdm(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  Words: TWords;
  SubOp, Reg, Cnt: Integer;
  Addr: LongWord;
begin
  F := @Forms[FormIdx - 1];
  Words.W[0] := Op; Words.N := 1;
  Words.W[1] := C.FetchW; Words.N := 2;
  SubOp := Op and 15;
  Reg := (Words.W[1] shr 8) and 15;
  Cnt := (Words.W[1] and 15) + 1;
  if HasTrail(F^, trAddr) then
  begin
    Addr := C.FetchAddr;
    { X mode: the index register is always nibble 2 of the first word
      (5Cx1 load, 5Cx9 store); nibble 2 = 0 is the DA form. The form
      table marks the store's register-list field (word 2) as an index,
      so it must not be consulted here. }
    if NibOf(Words, 2) <> 0 then
      Addr := TCore.AddrAdd(Addr, C.Rw(NibOf(Words, 2)));
  end
  else
    Addr := C.AddrFromReg(NibOf(Words, 2) and $E);
  while Cnt > 0 do
  begin
    if SubOp = 1 then
      C.SetRw(Reg, C.RdW(Addr))
    else
      C.WrW(Addr, C.Rw(Reg));
    Addr := TCore.AddrAdd(Addr, 2);
    { Register numbers wrap from 15 back to 0. }
    Reg := (Reg + 1) and 15;
    Dec(Cnt);
  end;
end;

{ ================================================================ EX }

{ EX: exchange a register with another register or with memory. }
procedure Ex(C: TCore; Op: Word; FormIdx: Word; Sz: TSize);
var
  F: PFormRec;
  Words: TWords;
  Dst, SregN: Byte;
  Src, SrcAddr: LongWord;
  IsMem: Boolean;
  A, B: LongWord;
begin
  F := @Forms[FormIdx - 1];
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  Dst := NibOf(Words, F^.DPos);
  Src := SrcValue(C, F^, Words, Sz, SrcAddr, IsMem);
  if (not IsMem) and F^.HasS and (not F^.SIsN) then
  begin
    SregN := NibOf(Words, F^.SPos);
    A := Greg(C, Sz, Dst);
    B := Greg(C, Sz, SregN);
    Sreg(C, Sz, Dst, B);
    Sreg(C, Sz, SregN, A);
  end
  else
  begin
    A := RdSz(C, Sz, SrcAddr);
    B := Greg(C, Sz, Dst);
    Sreg(C, Sz, Dst, A);
    WrSz(C, Sz, SrcAddr, B);
  end;
end;

procedure OpEx(C: TCore; Op: Word; FormIdx: Word); begin Ex(C, Op, FormIdx, szW); end;
procedure OpExb(C: TCore; Op: Word; FormIdx: Word); begin Ex(C, Op, FormIdx, szB); end;

{ ============================================================ stack }

{ Push a word through any address register, not only the stack pointer. The
  address drops first, rounding down if it was odd, and then the store
  happens. }
procedure PushPairW(C: TCore; Reg: Integer; V: Word);
var
  Sp: Word;
begin
  if C.SegMode then
  begin
    Sp := C.Rw(Reg or 1);
    C.SetRw(Reg or 1, (Sp - 2 - (Sp and 1)) and $FFFF);
  end
  else
  begin
    Sp := C.Rw(Reg);
    C.SetRw(Reg, (Sp - 2 - (Sp and 1)) and $FFFF);
  end;
  C.WrW(C.AddrFromReg(Reg), V);
end;

{ The same for a long, which takes 4 bytes. }
procedure PushPairL(C: TCore; Reg: Integer; V: LongWord);
var
  Sp: Word;
begin
  if C.SegMode then
  begin
    Sp := C.Rw(Reg or 1);
    C.SetRw(Reg or 1, (Sp - 4 - (Sp and 1)) and $FFFF);
  end
  else
  begin
    Sp := C.Rw(Reg);
    C.SetRw(Reg, (Sp - 4 - (Sp and 1)) and $FFFF);
  end;
  C.WrL(C.AddrFromReg(Reg), V);
end;

{ Pop a word: load, then step the address register up. }
function PopPairW(C: TCore; Reg: Integer): Word;
var
  Sp: Word;
begin
  Result := C.RdW(C.AddrFromReg(Reg));
  if C.SegMode then
  begin
    Sp := C.Rw(Reg or 1);
    C.SetRw(Reg or 1, (Sp + 2 - (Sp and 1)) and $FFFF);
  end
  else
  begin
    Sp := C.Rw(Reg);
    C.SetRw(Reg, (Sp + 2 - (Sp and 1)) and $FFFF);
  end;
end;

{ Pop a long. }
function PopPairL(C: TCore; Reg: Integer): LongWord;
var
  Sp: Word;
begin
  Result := C.RdL(C.AddrFromReg(Reg));
  if C.SegMode then
  begin
    Sp := C.Rw(Reg or 1);
    C.SetRw(Reg or 1, (Sp + 4 - (Sp and 1)) and $FFFF);
  end
  else
  begin
    Sp := C.Rw(Reg);
    C.SetRw(Reg, (Sp + 4 - (Sp and 1)) and $FFFF);
  end;
end;

{ PUSH: the value can be an immediate, a memory operand or a register. }
procedure OpPush(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  Words: TWords;
  Addr, Val: LongWord;
  SregN: Byte;
begin
  F := @Forms[FormIdx - 1];
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  if ftImm16 in FormTags[FormIdx] then
    Val := C.FetchW
  else if HasTrail(F^, trAddr) then
  begin
    Addr := C.FetchAddr;
    if F^.SIsN then
      Addr := TCore.AddrAdd(Addr, C.Rw(NibOf(Words, F^.SPos)));
    Val := C.RdW(Addr);
  end
  else if F^.HasS then
  begin
    SregN := NibOf(Words, F^.SPos);
    if F^.SIsN then
      Val := C.RdW(C.AddrFromReg(SregN))
    else
      Val := C.Rw(SregN);
  end
  else
    raise EMachineError.Create('push form ' + F^.Handler);
  PushPairW(C, NibOf(Words, F^.DPos), Val);
end;

{ PUSHL: as PUSH, for a long. }
procedure OpPushl(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  Words: TWords;
  Addr, Val, Hi, Lo: LongWord;
  SregN: Byte;
begin
  F := @Forms[FormIdx - 1];
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  if ftImm32 in FormTags[FormIdx] then
  begin
    Hi := C.FetchW;
    Lo := C.FetchW;
    Val := (Hi shl 16) or Lo;
  end
  else if HasTrail(F^, trAddr) then
  begin
    Addr := C.FetchAddr;
    if F^.SIsN then
      Addr := TCore.AddrAdd(Addr, C.Rw(NibOf(Words, F^.SPos)));
    Val := C.RdL(Addr);
  end
  else if F^.HasS then
  begin
    SregN := NibOf(Words, F^.SPos);
    if F^.SIsN then
      Val := C.RdL(C.AddrFromReg(SregN))
    else
      Val := C.Rl(SregN);
  end
  else
    raise EMachineError.Create('pushl form ' + F^.Handler);
  PushPairL(C, NibOf(Words, F^.DPos), Val);
end;

{ POP: the destination can be a register or a memory operand. }
procedure OpPop(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  Words: TWords;
  Addr: LongWord;
  Val: Word;
begin
  F := @Forms[FormIdx - 1];
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  { The value is popped before the destination address is worked out. }
  Val := PopPairW(C, NibOf(Words, F^.SPos));
  if HasTrail(F^, trAddr) then
  begin
    Addr := C.FetchAddr;
    if F^.DIsN then
      Addr := TCore.AddrAdd(Addr, C.Rw(NibOf(Words, F^.DPos)));
    C.WrW(Addr, Val);
  end
  else if F^.DIsN then
    C.WrW(C.AddrFromReg(NibOf(Words, F^.DPos)), Val)
  else
    C.SetRw(NibOf(Words, F^.DPos), Val);
end;

{ POPL: as POP, for a long. }
procedure OpPopl(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  Words: TWords;
  Addr: LongWord;
  Val: LongWord;
begin
  F := @Forms[FormIdx - 1];
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  Val := PopPairL(C, NibOf(Words, F^.SPos));
  if HasTrail(F^, trAddr) then
  begin
    Addr := C.FetchAddr;
    if F^.DIsN then
      Addr := TCore.AddrAdd(Addr, C.Rw(NibOf(Words, F^.DPos)));
    C.WrL(Addr, Val);
  end
  else if F^.DIsN then
    C.WrL(C.AddrFromReg(NibOf(Words, F^.DPos)), Val)
  else
    C.SetRl(NibOf(Words, F^.DPos), Val);
end;

{ ======================================================== mult/div }

{ MULT: signed 16 x 16 to 32 bits. The destination pair's low word is one
  factor and the whole pair receives the product. }
procedure OpMult(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  Words: TWords;
  Src, Addr: LongWord;
  IsMem: Boolean;
  Dst: Byte;
  Res: Int64;
  ZsRes: LongWord;
begin
  F := @Forms[FormIdx - 1];
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  Src := SrcValue(C, F^, Words, szW, Addr, IsMem);
  Dst := NibOf(Words, F^.DPos);
  { MAME MULTW: long register truncated to its low word, signed multiply }
  Res := Int64(SmallInt(C.Rl(Dst) and $FFFF)) * Int64(SmallInt(Src));
  C.SetRl(Dst, LongWord(Res) and $FFFFFFFF);
  C.Fcw := C.Fcw and not (F_C or F_Z or F_S or F_PV);
  ZsRes := LongWord(Res) and $FFFFFFFF;
  C.Zs(ZsRes, 32, $FFFFFFFF);
  { C reports that the product does not fit in 16 bits, so the high word
    matters. }
  if (Res < -$8000) or (Res >= $8000) then
    C.Fcw := C.Fcw or F_C;
end;

{ The 64-bit version of TCore.Zs. }
procedure Zs64(C: TCore; var Res: QWord; Bits: Integer; Mask: QWord);
begin
  Res := Res and Mask;
  if Res = 0 then
    C.Fcw := C.Fcw or F_Z
  else if (Res and (QWord(1) shl (Bits - 1))) <> 0 then
    C.Fcw := C.Fcw or F_S;
end;

{ MULTL: signed 32 x 32 to 64 bits, with the result in a register quad. }
procedure OpMultl(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  Words: TWords;
  Src, Addr: LongWord;
  IsMem: Boolean;
  Dst: Byte;
  Res: Int64;
  ZsRes: QWord;
begin
  F := @Forms[FormIdx - 1];
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  Src := SrcValue(C, F^, Words, szL, Addr, IsMem);
  Dst := NibOf(Words, F^.DPos);
  { MAME MULTL: quad truncated to low long, signed 64-bit multiply
    (both operands sign-extended from 32 bits) }
  Res := Int64(LongInt(C.Rq(Dst) and $FFFFFFFF)) *
         Int64(LongInt(Src and $FFFFFFFF));
  C.SetRq(Dst, QWord(Res));
  C.Fcw := C.Fcw and not (F_C or F_Z or F_S or F_PV);
  ZsRes := QWord(Res);
  Zs64(C, ZsRes, 64, QWord($FFFFFFFFFFFFFFFF));
  { C reports that the product does not fit in 32 bits. }
  if (Res < -$80000000) or (Res >= $80000000) then
    C.Fcw := C.Fcw or F_C;
end;

{ Signed division for DIV and DIVL. Dest is the dividend, Val the divisor
  and Bits the quotient's width. SetRes picks the register layout of the
  result: 0 for a pair (word remainder, word quotient), 1 for a quad (long
  remainder, long quotient). The remainder is in the high half. }
procedure DivGeneric(C: TCore; Dest, Val: Int64; Bits: Integer;
  SetRes: Integer; Dst: Byte);
var
  QSign: Boolean;
  Q, Rem, Lim, Half: Int64;
  Mask: LongWord;
  ZsRes: LongWord;
begin
  C.Fcw := C.Fcw and not (F_C or F_Z or F_S or F_PV);
  { Dividing by zero does not trap: it sets Z and P/V and leaves the
    registers as they were. }
  if Val = 0 then
  begin
    C.Fcw := C.Fcw or F_Z or F_PV;
    Exit;
  end;
  { Divide the magnitudes and then restore the signs. The quotient rounds
    toward zero and the remainder takes the dividend's sign. }
  QSign := (Dest < 0) <> (Val < 0);
  Q := Abs(Dest) div Abs(Val);
  Rem := Abs(Dest) mod Abs(Val);
  if QSign then
    Q := -Q;
  if Dest < 0 then
    Rem := -Rem;
  Lim := (Int64(1) shl (Bits - 1)) - 1;
  Mask := LongWord((Int64(1) shl Bits) - 1);
  { The quotient does not fit. P/V says so. When it is over by only one
    bit, C is set and S holds the sign, which between them give software
    the missing bit. Note that the registers are still written below, with
    a truncated quotient. }
  if (Q < -(Int64(1) shl (Bits - 1))) or (Q > Lim) then
  begin
    C.Fcw := C.Fcw or F_PV;
    if Q < 0 then
      Half := -((-Q) div 2)
    else
      Half := Q div 2;
    if (-(Int64(1) shl (Bits - 1)) <= Half) and (Half <= Lim) then
    begin
      if Q < 0 then
        C.Fcw := C.Fcw or F_S;
      C.Fcw := C.Fcw or F_C;
    end;
  end
  else
  begin
    ZsRes := LongWord(Q) and Mask;
    C.Zs(ZsRes, Bits, Mask);
  end;
  if SetRes = 0 then
    C.SetRl(Dst, ((LongWord(Rem) and $FFFF) shl 16) or (LongWord(Q) and $FFFF))
  else
    C.SetRq(Dst, (QWord(LongWord(Rem) and $FFFFFFFF) shl 32) or
                 (QWord(LongWord(Q)) and $FFFFFFFF));
end;

{ DIV: 32-bit dividend in a pair, 16-bit divisor. }
procedure OpDiv(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  Words: TWords;
  Src, Addr: LongWord;
  IsMem: Boolean;
begin
  F := @Forms[FormIdx - 1];
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  Src := SrcValue(C, F^, Words, szW, Addr, IsMem);
  DivGeneric(C, Int64(LongInt(C.Rl(NibOf(Words, F^.DPos)))),
             Int64(SmallInt(Src)), 16, 0, NibOf(Words, F^.DPos));
end;

{ DIVL: 64-bit dividend in a quad, 32-bit divisor. }
procedure OpDivl(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  Words: TWords;
  Src, Addr: LongWord;
  IsMem: Boolean;
begin
  F := @Forms[FormIdx - 1];
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  Src := SrcValue(C, F^, Words, szL, Addr, IsMem);
  DivGeneric(C, Int64(C.Rq(NibOf(Words, F^.DPos))),
             Int64(LongInt(Src and $FFFFFFFF)), 32, 1, NibOf(Words, F^.DPos));
end;

{ ================================================= shifts/rotates }

{ Shifts by a constant: SLA, SRA, SLL, SRL at each size. The assembler's
  left and right forms are one instruction, whose count word is positive
  for left and negative for right. }
procedure ShiftStatic(C: TCore; Op: Word; KindIn: TOpKind; Sz: TSize);
var
  Mask: LongWord;
  Bits: Integer;
  Raw, Cnt, Dst, Res, Prev, V, CBit: LongWord;
  SigCnt: Integer;
  Kind: TOpKind;
  I: Integer;
begin
  Mask := SizeMask[Sz];
  Bits := SizeBits[Sz];
  Raw := C.FetchW;
  if Sz = szB then
    SigCnt := ShortInt(Raw and $FF)
  else
    SigCnt := SmallInt(Raw);
  Kind := KindIn;
  { A negative count turns the shift into its right-hand version. }
  if SigCnt < 0 then
  begin
    Cnt := LongWord(-SigCnt);
    if Kind = okSll then
      Kind := okSrl
    else if Kind = okSla then
      Kind := okSra;
  end
  else
    Cnt := LongWord(SigCnt);
  Cnt := Cnt and $FF;
  Dst := (Op shr 4) and 15;
  Res := Greg(C, Sz, Dst);
  C.Fcw := C.Fcw and not (F_C or F_Z or F_S or F_PV);
  V := 0;
  CBit := 0;
  { Shift one place at a time so the flags come out right. CBit ends up as
    the last bit shifted out. V collects whether the sign bit changed at
    any step, not just between start and finish. }
  for I := 1 to Cnt do
  begin
    Prev := Res;
    if (Kind = okSll) or (Kind = okSla) then
    begin
      CBit := Res and (LongWord(1) shl (Bits - 1));
      Res := (Res shl 1) and Mask;
    end
    else if Kind = okSrl then
    begin
      CBit := Res and 1;
      Res := Res shr 1;
    end
    { Arithmetic right shift: the sign bit is copied back in. }
    else
    begin
      CBit := Res and 1;
      Res := (Res shr 1) or (Res and (LongWord(1) shl (Bits - 1)));
    end;
    V := V or ((Res xor Prev) and (LongWord(1) shl (Bits - 1)));
  end;
  C.Zs(Res, Bits, Mask);
  if CBit <> 0 then
    C.Fcw := C.Fcw or F_C;
  if V <> 0 then
    C.Fcw := C.Fcw or F_PV;
  Sreg(C, Sz, Dst, Res);
end;

procedure OpSllb(C: TCore; Op: Word; FormIdx: Word); begin ShiftStatic(C, Op, okSll, szB); end;
procedure OpSlab(C: TCore; Op: Word; FormIdx: Word); begin ShiftStatic(C, Op, okSla, szB); end;
procedure OpSll(C: TCore; Op: Word; FormIdx: Word); begin ShiftStatic(C, Op, okSll, szW); end;
procedure OpSla(C: TCore; Op: Word; FormIdx: Word); begin ShiftStatic(C, Op, okSla, szW); end;
procedure OpSlll(C: TCore; Op: Word; FormIdx: Word); begin ShiftStatic(C, Op, okSll, szL); end;
procedure OpSlal(C: TCore; Op: Word; FormIdx: Word); begin ShiftStatic(C, Op, okSla, szL); end;

{ SDA and SDL: as ShiftStatic, but the count comes from the low byte of a
  register. A count of 0 changes nothing except the flags. }
procedure ShiftDyn(C: TCore; Op: Word; FormIdx: Word; Kind: TOpKind; Sz: TSize);
var
  F: PFormRec;
  Words: TWords;
  Mask: LongWord;
  Bits: Integer;
  Dst, Src: Byte;
  CntS: Integer;
  Cnt, Res, Prev, V, CBit: LongWord;
  I: Integer;
begin
  F := @Forms[FormIdx - 1];
  Mask := SizeMask[Sz];
  Bits := SizeBits[Sz];
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  Dst := NibOf(Words, F^.DPos);
  Src := NibOf(Words, F^.SPos);
  CntS := ShortInt(C.Rw(Src) and $FF);
  Res := Greg(C, Sz, Dst);
  C.Fcw := C.Fcw and not (F_C or F_Z or F_S or F_PV);
  V := 0;
  CBit := 0;
  Cnt := LongWord(Abs(CntS));
  for I := 1 to Cnt do
  begin
    Prev := Res;
    if CntS > 0 then
    begin
      CBit := Res and (LongWord(1) shl (Bits - 1));
      Res := (Res shl 1) and Mask;
    end
    else
    begin
      CBit := Res and 1;
      { Arithmetic keeps the sign on the way right; logical shifts in a 0.
        Left shifts are the same for both. }
      if Kind = okSda then
        Res := (Res shr 1) or (Res and (LongWord(1) shl (Bits - 1)))
      else
        Res := Res shr 1;
    end;
    V := V or ((Res xor Prev) and (LongWord(1) shl (Bits - 1)));
  end;
  C.Zs(Res, Bits, Mask);
  if CBit <> 0 then
    C.Fcw := C.Fcw or F_C;
  if V <> 0 then
    C.Fcw := C.Fcw or F_PV;
  Sreg(C, Sz, Dst, Res);
end;

procedure OpSdab(C: TCore; Op: Word; FormIdx: Word); begin ShiftDyn(C, Op, FormIdx, okSda, szB); end;
procedure OpSdlb(C: TCore; Op: Word; FormIdx: Word); begin ShiftDyn(C, Op, FormIdx, okSdl, szB); end;
procedure OpSda(C: TCore; Op: Word; FormIdx: Word); begin ShiftDyn(C, Op, FormIdx, okSda, szW); end;
procedure OpSdl(C: TCore; Op: Word; FormIdx: Word); begin ShiftDyn(C, Op, FormIdx, okSdl, szW); end;
procedure OpSdal(C: TCore; Op: Word; FormIdx: Word); begin ShiftDyn(C, Op, FormIdx, okSda, szL); end;
procedure OpSdll(C: TCore; Op: Word; FormIdx: Word); begin ShiftDyn(C, Op, FormIdx, okSdl, szL); end;

{ Rotates by one or two places. RL and RR rotate the operand by itself; RLC
  and RRC rotate it through the carry flag, so the carry is an extra bit of
  the operand. }
procedure Rot(C: TCore; Op: Word; Kind: TOpKind; Sz: TSize);
var
  Mask: LongWord;
  Bits: Integer;
  Cnt, Dst, Res, Prev, V, Msb, Lsb, Cin: LongWord;
  CarryIn: Boolean;
  First: Boolean;
  I: Integer;
begin
  Mask := SizeMask[Sz];
  Bits := SizeBits[Sz];
  { Bit 1 of the opcode selects two places instead of one. }
  Cnt := 1 + ((Op shr 1) and 1);
  Dst := (Op shr 4) and 15;
  Res := Greg(C, Sz, Dst);
  { The incoming carry is saved because the flags are cleared before the
    first step uses it. }
  CarryIn := (C.Fcw and F_C) <> 0;
  C.Fcw := C.Fcw and not (F_C or F_Z or F_S or F_PV);
  V := 0;
  First := True;
  for I := 1 to Cnt do
  begin
    Prev := Res;
    if Kind = okRl then
    begin
      Msb := Res and (LongWord(1) shl (Bits - 1));
      Res := ((Res shl 1) or (LongWord(1) * Ord(Msb <> 0))) and Mask;
      if Msb <> 0 then
        C.Fcw := C.Fcw or F_C
      else
        C.Fcw := C.Fcw and not F_C;
    end
    else if Kind = okRlc then
    begin
      if First then
        { The first step takes the original carry, the second the carry
          that the first produced. }
        Cin := LongWord(Ord(CarryIn))
      else
        Cin := LongWord(Ord((C.Fcw and F_C) <> 0));
      Msb := Res and (LongWord(1) shl (Bits - 1));
      Res := ((Res shl 1) or Cin) and Mask;
      if Msb <> 0 then
        C.Fcw := C.Fcw or F_C
      else
        C.Fcw := C.Fcw and not F_C;
    end
    else if Kind = okRr then
    begin
      Lsb := Res and 1;
      Res := (Res shr 1) or (Lsb shl (Bits - 1));
    end
    else
    begin
      if First then
        Cin := LongWord(Ord(CarryIn))
      else
        Cin := LongWord(Ord((C.Fcw and F_C) <> 0));
      Lsb := Res and 1;
      Res := (Res shr 1) or (Cin shl (Bits - 1));
      if Lsb <> 0 then
        C.Fcw := C.Fcw or F_C
      else
        C.Fcw := C.Fcw and not F_C;
    end;
    V := V or ((Res xor Prev) and (LongWord(1) shl (Bits - 1)));
    First := False;
  end;
  C.Zs(Res, Bits, Mask);
  { For RR, the bit that left at the bottom is now the top bit, so C is
    copied from there. }
  if (Kind = okRr) and ((Res and (LongWord(1) shl (Bits - 1))) <> 0) then
    C.Fcw := C.Fcw or F_C;
  if V <> 0 then
    C.Fcw := C.Fcw or F_PV;
  Sreg(C, Sz, Dst, Res);
end;

procedure OpRlb(C: TCore; Op: Word; FormIdx: Word); begin Rot(C, Op, okRl, szB); end;
procedure OpRl(C: TCore; Op: Word; FormIdx: Word); begin Rot(C, Op, okRl, szW); end;
procedure OpRlcb(C: TCore; Op: Word; FormIdx: Word); begin Rot(C, Op, okRlc, szB); end;
procedure OpRlc(C: TCore; Op: Word; FormIdx: Word); begin Rot(C, Op, okRlc, szW); end;
procedure OpRrb(C: TCore; Op: Word; FormIdx: Word); begin Rot(C, Op, okRr, szB); end;
procedure OpRr(C: TCore; Op: Word; FormIdx: Word); begin Rot(C, Op, okRr, szW); end;
procedure OpRrcb(C: TCore; Op: Word; FormIdx: Word); begin Rot(C, Op, okRrc, szB); end;
procedure OpRrc(C: TCore; Op: Word; FormIdx: Word); begin Rot(C, Op, okRrc, szW); end;

{ RLDB rotates decimal digits left between two byte registers: A's low
  digit moves to its high digit, B's low digit fills A's low digit, and A's
  old high digit goes into B's low digit. B's high digit is untouched. A
  chain of these shifts a multi-digit BCD number. }
procedure OpRldb(C: TCore; Op: Word; FormIdx: Word);
var
  A, B, Tmp: Byte;
begin
  A := (Op shr 4) and 15;
  B := Op and 15;
  Tmp := C.Rb(A);
  C.SetRb(A, ((C.Rb(A) shl 4) or (C.Rb(B) and $0F)) and $FF);
  C.SetRb(B, (C.Rb(B) and $F0) or (Tmp shr 4));
  { Z and S describe the final value of B. }
  C.Fcw := C.Fcw and not (F_Z or F_S);
  if C.Rb(B) = 0 then
    C.Fcw := C.Fcw or F_Z
  else if (C.Rb(B) and $80) <> 0 then
    C.Fcw := C.Fcw or F_S;
end;

{ RRDB: the same rotation in the other direction. }
procedure OpRrdb(C: TCore; Op: Word; FormIdx: Word);
var
  A, B, Tmp: Byte;
begin
  A := (Op shr 4) and 15;
  B := Op and 15;
  Tmp := C.Rb(A);
  C.SetRb(A, ((C.Rb(A) shr 4) or (C.Rb(B) shl 4)) and $FF);
  C.SetRb(B, (C.Rb(B) and $F0) or (Tmp and $0F));
  C.Fcw := C.Fcw and not (F_Z or F_S);
  if C.Rb(B) = 0 then
    C.Fcw := C.Fcw or F_Z
  else if (C.Rb(B) and $80) <> 0 then
    C.Fcw := C.Fcw or F_S;
end;

{ ================================================== control flow }

{ JR: a conditional jump of -128 to +127 words, taken from the end of the
  instruction. }
procedure OpJr(C: TCore; Op: Word; FormIdx: Word);
var
  Cond: Integer;
  Dsp: Integer;
begin
  Cond := (Op shr 8) and 15;
  Dsp := ShortInt(Op and $FF) * 2;
  if C.Cc(Cond) then
    C.SetPc(TCore.AddrAdd(C.Pc, LongWord(Dsp)));
end;

{ DJNZ: count a word register down and loop until it is 0. The jump is
  always backwards, by up to 127 words. }
procedure OpDjnz(C: TCore; Op: Word; FormIdx: Word);
var
  D: Integer;
  Dsp, V: LongWord;
begin
  D := (Op shr 8) and 15;
  Dsp := 2 * (Op and $7F);
  V := (LongWord(C.Rw(D)) - 1) and $FFFF;
  C.SetRw(D, V);
  if V <> 0 then
    C.SetPc(TCore.AddrSub(C.Pc, Dsp));
end;

{ DBJNZ: the same with a byte register. }
procedure OpDbjnz(C: TCore; Op: Word; FormIdx: Word);
var
  D: Integer;
  Dsp, V: LongWord;
begin
  D := (Op shr 8) and 15;
  Dsp := 2 * (Op and $7F);
  V := (LongWord(C.Rb(D)) - 1) and $FF;
  C.SetRb(D, V);
  if V <> 0 then
    C.SetPc(TCore.AddrSub(C.Pc, Dsp));
end;

{ CALR: call relative to the PC. The 12-bit displacement is subtracted, so
  going forward means a negative field, which has bit 11 set. }
procedure OpCalr(C: TCore; Op: Word; FormIdx: Word);
var
  D, Dsp: LongWord;
begin
  D := Op and $FFF;
  if (D and $800) <> 0 then
    Dsp := $1000 - 2 * (D and $7FF)
  else
    Dsp := LongWord(-2 * Integer(D and $7FF));
  C.PushPC;
  C.SetPc(TCore.AddrAdd(C.Pc, Dsp));
end;

{ JP: jump to an address, an indexed address or a register's address if the
  condition holds. The operand words are consumed either way. }
procedure OpJp(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  Words: TWords;
  Cond: Byte;
  Addr: LongWord;
begin
  F := @Forms[FormIdx - 1];
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  Cond := NibOf(Words, F^.CPos);
  if HasTrail(F^, trAddr) then
  begin
    Addr := C.FetchAddr;
    if F^.HasS and F^.SIsN then
      Addr := TCore.AddrAdd(Addr, C.Rw(NibOf(Words, F^.SPos)));
    if C.Cc(Cond) then
      C.SetPcAddr(Addr);
  end
  else if C.Cc(Cond) then
    C.SetPcReg(NibOf(Words, F^.DPos));
end;

{ CALL: push the address of the next instruction, then jump. }
procedure OpCall(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  Words: TWords;
  Addr: LongWord;
begin
  F := @Forms[FormIdx - 1];
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  if HasTrail(F^, trAddr) then
  begin
    Addr := C.FetchAddr;
    if F^.HasS and F^.SIsN then
      Addr := TCore.AddrAdd(Addr, C.Rw(NibOf(Words, F^.SPos)));
    C.PushPC;
    C.SetPcAddr(Addr);
  end
  else
  begin
    C.PushPC;
    C.SetPcReg(NibOf(Words, F^.DPos));
  end;
end;

{ RET: return if the condition holds. }
procedure OpRet(C: TCore; Op: Word; FormIdx: Word);
begin
  if C.Cc(Op and 15) then
  begin
    if C.SegMode then
      C.SetPcLong(C.PopL)
    else
      C.SetPc(C.PopW);
  end;
end;

{ IRET: leave a trap or interrupt handler. It undoes DeliverTrap: drop the
  identifier word, then restore the FCW and the PC. The FCW is loaded last
  because it may switch away from the stack in use. }
procedure OpIret(C: TCore; Op: Word; FormIdx: Word);
var
  Fcw: Word;
begin
  if C.Priv then
    Exit;
  C.PopW;
  Fcw := C.PopW;
  if C.SegMode then
    C.SetPcLong(C.PopL)
  else
    C.SetPc(C.PopW);
  C.ChangeFcw(Fcw);
end;

{ HALT: stop until an interrupt arrives. }
procedure OpHalt(C: TCore; Op: Word; FormIdx: Word);
begin
  if C.Priv then
    Exit;
  C.Halt := True;
end;

procedure OpNop(C: TCore; Op: Word; FormIdx: Word);
begin
end;

{ SC and BPT only raise a request here. The trap itself is delivered at the
  start of the next step, with the PC already past this instruction. }
procedure OpSc(C: TCore; Op: Word; FormIdx: Word);
begin
  C.TrapReq := TRAP_SYSCALL;
end;

procedure OpBpt(C: TCore; Op: Word; FormIdx: Word);
begin
  C.TrapReq := TRAP_BREAKPOINT;
end;

{ ======================================================== block }

{ LDI, LDIR, LDD, LDDR: copy one element from memory to memory, step both
  pointers and count down.

  The second word holds the count register, the other pointer register and
  a last digit whose bit 3 is set for the non-repeating forms. A repeating
  instruction does one element per step and then moves the PC back onto
  itself. Interrupts can therefore be taken between elements, as on the
  real chip. }
procedure BlockMove(C: TCore; Op: Word; FormIdx: Word; Down: Boolean; Sz: TSize);
var
  W2, SrcReg, Cnt, DstReg, Cc, Step, Sa, Da, NewCnt: LongWord;
begin
  W2 := C.FetchW;
  SrcReg := (Op shr 4) and 15;
  Cnt := (W2 shr 8) and 15;
  DstReg := (W2 shr 4) and 15;
  Cc := W2 and 15;
  if Sz = szB then
    Step := 1
  else
    Step := 2;
  Sa := C.AddrFromReg(SrcReg);
  Da := C.AddrFromReg(DstReg);
  if Sz = szB then
    C.WrB(Da, C.RdB(Sa))
  else
    C.WrW(Da, C.RdW(Sa));
  if Down then
    Step := LongWord(-Integer(Step));
  C.AddToAddrReg(SrcReg, Step);
  C.AddToAddrReg(DstReg, Step);
  NewCnt := (LongWord(C.Rw(Cnt)) - 1) and $FFFF;
  C.SetRw(Cnt, NewCnt);
  { P/V is set when the count runs out. }
  if NewCnt <> 0 then
  begin
    C.Fcw := C.Fcw and not F_PV;
    if (Cc and 8) = 0 then
      { Back over both instruction words, to run the same instruction
        again. }
      C.Advance(LongWord(-4));
  end
  else
    C.Fcw := C.Fcw or F_PV;
end;

{ CPI, CPIR, CPD, CPDR: compare a register with successive memory elements.
  Z is set when the chosen condition holds, and the repeating forms stop
  there or when the count runs out. }
procedure BlockCp(C: TCore; Op: Word; FormIdx: Word; Down, Rep: Boolean; Sz: TSize);
var
  W2, SrcReg, Cnt, Dst, Cc, Step, Sa, NewCnt: LongWord;
begin
  W2 := C.FetchW;
  SrcReg := (Op shr 4) and 15;
  Cnt := (W2 shr 8) and 15;
  Dst := (W2 shr 4) and 15;
  Cc := W2 and 15;
  if Sz = szB then
    Step := 1
  else
    Step := 2;
  Sa := C.AddrFromReg(SrcReg);
  if Sz = szB then
    { KSub is used for its flags. Passing False for ByteOp keeps it from
      changing DA and H. }
    C.KSub(C.Rb(Dst), C.RdB(Sa), $FF, 8, False)
  else
    C.KSub(C.Rw(Dst), C.RdW(Sa), $FFFF, 16, False);
  { Z no longer means "equal"; it means "the condition in the instruction
    was met". }
  if C.Cc(Cc) then
    C.Fcw := C.Fcw or F_Z
  else
    C.Fcw := C.Fcw and not F_Z;
  if Down then
    Step := LongWord(-Integer(Step));
  C.AddToAddrReg(SrcReg, Step);
  NewCnt := (LongWord(C.Rw(Cnt)) - 1) and $FFFF;
  C.SetRw(Cnt, NewCnt);
  if NewCnt <> 0 then
  begin
    C.Fcw := C.Fcw and not F_PV;
    if Rep and ((C.Fcw and F_Z) = 0) then
      C.Advance(LongWord(-4));
  end
  else
    C.Fcw := C.Fcw or F_PV;
end;

{ CPSI, CPSIR, CPSD, CPSDR: compare two memory strings element by element,
  otherwise as BlockCp. }
procedure BlockString(C: TCore; Op: Word; FormIdx: Word; Down, Rep: Boolean; Sz: TSize);
var
  W2, SrcReg, Cnt, DstReg, Cc, Step, Sa, Da, NewCnt: LongWord;
begin
  W2 := C.FetchW;
  SrcReg := (Op shr 4) and 15;
  Cnt := (W2 shr 8) and 15;
  DstReg := (W2 shr 4) and 15;
  Cc := W2 and 15;
  if Sz = szB then
    Step := 1
  else
    Step := 2;
  Sa := C.AddrFromReg(SrcReg);
  Da := C.AddrFromReg(DstReg);
  if Sz = szB then
    C.KSub(C.RdB(Da), C.RdB(Sa), $FF, 8, False)
  else
    C.KSub(C.RdW(Da), C.RdW(Sa), $FFFF, 16, False);
  if C.Cc(Cc) then
    C.Fcw := C.Fcw or F_Z
  else
    C.Fcw := C.Fcw and not F_Z;
  if Down then
    Step := LongWord(-Integer(Step));
  C.AddToAddrReg(SrcReg, Step);
  C.AddToAddrReg(DstReg, Step);
  NewCnt := (LongWord(C.Rw(Cnt)) - 1) and $FFFF;
  C.SetRw(Cnt, NewCnt);
  if NewCnt <> 0 then
  begin
    C.Fcw := C.Fcw and not F_PV;
    if Rep and ((C.Fcw and F_Z) = 0) then
      C.Advance(LongWord(-4));
  end
  else
    C.Fcw := C.Fcw or F_PV;
end;

{ TRIB and its relatives: translate a string in place. Each byte is
  replaced by the entry it selects in a 256-byte table. }
procedure TrInplace(C: TCore; Op: Word; Down, Rep: Boolean);
var
  W2, DstReg, Cnt, Tbl, Da, Xlt, NewCnt: LongWord;
begin
  W2 := C.FetchW;
  DstReg := (Op shr 4) and 15;
  Cnt := (W2 shr 8) and 15;
  Tbl := (W2 shr 4) and 15;
  Da := C.AddrFromReg(DstReg);
  Xlt := C.RdB(TCore.AddrAdd(C.AddrFromReg(Tbl), C.RdB(Da)));
  C.WrB(Da, Xlt);
  { The table entry is also left in RH1. The architecture calls RH1's
    contents undefined afterwards. }
  C.SetRb(1, Xlt);
  if Down then
    C.SubFromAddrReg(DstReg, 1)
  else
    C.AddToAddrReg(DstReg, 1);
  NewCnt := (LongWord(C.Rw(Cnt)) - 1) and $FFFF;
  C.SetRw(Cnt, NewCnt);
  if NewCnt <> 0 then
  begin
    C.Fcw := C.Fcw and not F_PV;
    if Rep then
      C.Advance(LongWord(-4));
  end
  else
    C.Fcw := C.Fcw or F_PV;
end;

{ TRTIB and its relatives: look each byte up in a table without changing
  the string. The entry goes to RH1, and the repeating forms stop at the
  first non-zero one. This is how a string is scanned for any of a set of
  characters. }
procedure TrTest(C: TCore; Op: Word; Down, Rep: Boolean);
var
  W2, DstReg, Cnt, Tbl, Da, Xlt, NewCnt: LongWord;
begin
  W2 := C.FetchW;
  DstReg := (Op shr 4) and 15;
  Cnt := (W2 shr 8) and 15;
  Tbl := (W2 shr 4) and 15;
  Da := C.AddrFromReg(DstReg);
  Xlt := C.RdB(TCore.AddrAdd(C.AddrFromReg(Tbl), C.RdB(Da)));
  if Xlt <> 0 then
    C.Fcw := C.Fcw and not F_Z
  else
    C.Fcw := C.Fcw or F_Z;
  C.SetRb(1, Xlt);
  if Down then
    C.SubFromAddrReg(DstReg, 1)
  else
    C.AddToAddrReg(DstReg, 1);
  NewCnt := (LongWord(C.Rw(Cnt)) - 1) and $FFFF;
  C.SetRw(Cnt, NewCnt);
  if NewCnt <> 0 then
  begin
    C.Fcw := C.Fcw and not F_PV;
    if Rep and (Xlt = 0) then
      C.Advance(LongWord(-4));
  end
  else
    C.Fcw := C.Fcw or F_PV;
end;

{ Block instructions come in byte (opcode BA hex) and word (BB hex)
  versions. }
function BlockSz(FormIdx: Word): TSize; inline;
begin
  if ftByteBlock in FormTags[FormIdx] then
    Result := szB
  else
    Result := szW;
end;

{ In the block families one opcode word covers several instructions, and a
  digit of the second word tells them apart. These handlers turn that
  digit, read from the layout tags, into the direction and repeat
  arguments. }
procedure OpLdi(C: TCore; Op: Word; FormIdx: Word);
var F: PFormRec;
begin
  F := @Forms[FormIdx - 1];
  BlockMove(C, Op, FormIdx, ft1001 in FormTags[FormIdx], BlockSz(FormIdx));
end;

procedure OpLdir(C: TCore; Op: Word; FormIdx: Word);
var F: PFormRec;
begin
  F := @Forms[FormIdx - 1];
  BlockMove(C, Op, FormIdx, ft1001 in FormTags[FormIdx], BlockSz(FormIdx));
end;

procedure OpLdd(C: TCore; Op: Word; FormIdx: Word);
var F: PFormRec;
begin
  F := @Forms[FormIdx - 1];
  BlockMove(C, Op, FormIdx, ft1001 in FormTags[FormIdx], BlockSz(FormIdx));
end;

procedure OpLddr(C: TCore; Op: Word; FormIdx: Word);
var F: PFormRec;
begin
  F := @Forms[FormIdx - 1];
  BlockMove(C, Op, FormIdx, ft1001 in FormTags[FormIdx], BlockSz(FormIdx));
end;

procedure OpLdib(C: TCore; Op: Word; FormIdx: Word); begin OpLdi(C, Op, FormIdx); end;
procedure OpLdirb(C: TCore; Op: Word; FormIdx: Word); begin OpLdir(C, Op, FormIdx); end;
procedure OpLddb(C: TCore; Op: Word; FormIdx: Word); begin OpLdd(C, Op, FormIdx); end;
procedure OpLddrb(C: TCore; Op: Word; FormIdx: Word); begin OpLddr(C, Op, FormIdx); end;

{ All the compare-memory variants arrive here. }
procedure OpCpi(C: TCore; Op: Word; FormIdx: Word);
var F: PFormRec;
begin
  F := @Forms[FormIdx - 1];
  BlockCp(C, Op, FormIdx,
          (ft1000 in FormTags[FormIdx]) or (ft1100 in FormTags[FormIdx]),  { counting down }
          (ft0100 in FormTags[FormIdx]) or (ft1100 in FormTags[FormIdx]),  { repeating }
          BlockSz(FormIdx));
end;

procedure OpCpir(C: TCore; Op: Word; FormIdx: Word); begin OpCpi(C, Op, FormIdx); end;
procedure OpCpd(C: TCore; Op: Word; FormIdx: Word); begin OpCpi(C, Op, FormIdx); end;
procedure OpCpdr(C: TCore; Op: Word; FormIdx: Word); begin OpCpi(C, Op, FormIdx); end;
procedure OpCpib(C: TCore; Op: Word; FormIdx: Word); begin OpCpi(C, Op, FormIdx); end;
procedure OpCpirb(C: TCore; Op: Word; FormIdx: Word); begin OpCpi(C, Op, FormIdx); end;
procedure OpCpdb(C: TCore; Op: Word; FormIdx: Word); begin OpCpi(C, Op, FormIdx); end;
procedure OpCpdrb(C: TCore; Op: Word; FormIdx: Word); begin OpCpi(C, Op, FormIdx); end;

{ All the compare-strings variants arrive here. }
procedure OpCpsi(C: TCore; Op: Word; FormIdx: Word);
var F: PFormRec;
begin
  F := @Forms[FormIdx - 1];
  BlockString(C, Op, FormIdx,
              (ft1010 in FormTags[FormIdx]) or (ft1110 in FormTags[FormIdx]),  { counting down }
              (ft0110 in FormTags[FormIdx]) or (ft1110 in FormTags[FormIdx]),  { repeating }
              BlockSz(FormIdx));
end;

procedure OpCpsir(C: TCore; Op: Word; FormIdx: Word); begin OpCpsi(C, Op, FormIdx); end;
procedure OpCpsd(C: TCore; Op: Word; FormIdx: Word); begin OpCpsi(C, Op, FormIdx); end;
procedure OpCpsdr(C: TCore; Op: Word; FormIdx: Word); begin OpCpsi(C, Op, FormIdx); end;
procedure OpCpsib(C: TCore; Op: Word; FormIdx: Word); begin OpCpsi(C, Op, FormIdx); end;
procedure OpCpsirb(C: TCore; Op: Word; FormIdx: Word); begin OpCpsi(C, Op, FormIdx); end;
procedure OpCpsdb(C: TCore; Op: Word; FormIdx: Word); begin OpCpsi(C, Op, FormIdx); end;
procedure OpCpsdrb(C: TCore; Op: Word; FormIdx: Word); begin OpCpsi(C, Op, FormIdx); end;

{ Translate, in all four variants. }
procedure OpTrib(C: TCore; Op: Word; FormIdx: Word);
var F: PFormRec;
begin
  F := @Forms[FormIdx - 1];
  TrInplace(C, Op, (ft1000 in FormTags[FormIdx]) or (ft1100 in FormTags[FormIdx]),
            (ft0100 in FormTags[FormIdx]) or (ft1100 in FormTags[FormIdx]));
end;

procedure OpTrirb(C: TCore; Op: Word; FormIdx: Word);
var F: PFormRec;
begin
  F := @Forms[FormIdx - 1];
  TrInplace(C, Op, ft1100 in FormTags[FormIdx], True);
end;

procedure OpTrdb(C: TCore; Op: Word; FormIdx: Word); begin OpTrib(C, Op, FormIdx); end;
procedure OpTrdrb(C: TCore; Op: Word; FormIdx: Word); begin OpTrirb(C, Op, FormIdx); end;

{ Translate and test, in all four variants. }
procedure OpTrtib(C: TCore; Op: Word; FormIdx: Word);
var F: PFormRec;
begin
  F := @Forms[FormIdx - 1];
  TrTest(C, Op, (ft1010 in FormTags[FormIdx]) or (ft1110 in FormTags[FormIdx]),
         (ft0110 in FormTags[FormIdx]) or (ft1110 in FormTags[FormIdx]));
end;

procedure OpTrtirb(C: TCore; Op: Word; FormIdx: Word);
var F: PFormRec;
begin
  F := @Forms[FormIdx - 1];
  TrTest(C, Op, ft1110 in FormTags[FormIdx], True);
end;

procedure OpTrtdb(C: TCore; Op: Word; FormIdx: Word); begin OpTrtib(C, Op, FormIdx); end;
procedure OpTrtdrb(C: TCore; Op: Word; FormIdx: Word); begin OpTrtirb(C, Op, FormIdx); end;

{ ==================================================== flag ops }

{ TCC: set bit 0 of a register if the condition holds. Otherwise leave the
  register alone. }
procedure OpTcc(C: TCore; Op: Word; FormIdx: Word);
var
  D: Integer;
begin
  D := (Op shr 4) and 15;
  if C.Cc(Op and 15) then
    C.SetRw(D, C.Rw(D) or 1);
end;

procedure OpTccb(C: TCore; Op: Word; FormIdx: Word);
var
  D: Integer;
begin
  D := (Op shr 4) and 15;
  if C.Cc(Op and 15) then
    C.SetRb(D, C.Rb(D) or 1);
end;

{ These three name the flags to change with a mask in the opcode, in the
  same positions as in the FCW. }
procedure OpSetflg(C: TCore; Op: Word; FormIdx: Word);
begin
  C.Fcw := C.Fcw or (Op and FLAG_MASK4);
end;

procedure OpResflg(C: TCore; Op: Word; FormIdx: Word);
begin
  C.Fcw := C.Fcw and not (Op and FLAG_MASK4);
end;

procedure OpComflg(C: TCore; Op: Word; FormIdx: Word);
begin
  C.Fcw := C.Fcw xor (Op and FLAG_MASK4);
end;

{ ==================================================== ldctl }

{ LDCTL: move a word between a register and a control register. Bit 3 of
  the opcode set means towards the control register. Privileged. }
procedure OpLdctl(C: TCore; Op: Word; FormIdx: Word);
var
  Ctrl, Reg: Integer;
  V: Word;
begin
  if C.Priv then
    Exit;
  Ctrl := Op and 7;
  Reg := (Op shr 4) and 15;
  if (Op and $0008) <> 0 then
  begin
    V := C.Rw(Reg);
    case Ctrl of
      2: C.ChangeFcw(V);  { FCW: may switch mode and stacks }
      3: C.Refresh := V;  { refresh }
      4: C.PsapSeg := V;  { PSAP segment }
      5: C.PsapOff := V;  { PSAP offset }
      6: C.NspSeg := V;  { normal-mode R14 }
      7: C.NspOff := V;  { normal-mode R15 }
    end;
  end
  else
  begin
    case Ctrl of
      2: V := C.Fcw;
      3: V := C.Refresh;
      4: V := C.PsapSeg;
      5: V := C.PsapOff;
      6: V := C.NspSeg;
      7: V := C.NspOff;
    else V := 0;
    end;
    C.SetRw(Reg, V);
  end;
end;

procedure OpLdctlb(C: TCore; Op: Word; FormIdx: Word);
var
  Reg: Integer;
begin
  { LDCTLB moves the FLAGS byte only and is NOT privileged (Z8000 CPU
    manual, LDCTLB: "not privileged"); Coherent's libc uses it in
    user mode (signal return path, setjmp/longjmp). }
  Reg := (Op shr 4) and 15;
  if (Op and $0008) <> 0 then
    C.Fcw := (C.Fcw and $FF00) or (C.Rb(Reg) and $FC)
  else
    C.SetRb(Reg, C.Fcw and $FC);
end;

{ LDPS: load a new FCW and PC from memory in one step. The segmented block
  starts with a reserved word, as PSA entries do; the non-segmented one
  does not. }
procedure OpLdps(C: TCore; Op: Word; FormIdx: Word);
var
  F: PFormRec;
  A, NewFcw, NewPc: LongWord;
  Seg: Boolean;
begin
  if C.Priv then
    Exit;
  F := @Forms[FormIdx - 1];
  if feZ7900000000Addr in FormTags[FormIdx] then
    A := C.FetchAddr
  else
    A := C.AddrFromReg((Op shr 4) and 15);
  { Noted before the FCW is changed, because it decides how the PC is to be
    read. }
  Seg := C.SegMode;
  if Seg then
  begin
    NewFcw := C.RdW(TCore.AddrAdd(A, 2));
    NewPc := C.RdL(TCore.AddrAdd(A, 4));
  end
  else
  begin
    NewFcw := C.RdW(A);
    NewPc := C.RdW(TCore.AddrAdd(A, 2));
  end;
  C.ChangeFcw(NewFcw);
  if Seg then
    C.SetPcLong(NewPc)
  else
    C.SetPc(NewPc);
end;

{ ============================================ EPU escapes / misc }

{ An opcode meant for an extended processing unit such as a floating point
  chip. Without one it traps, so that software can emulate the unit. If the
  FCW claims that a unit is present, nothing is done. }
procedure OpExt(C: TCore; Op: Word; FormIdx: Word);
begin
  if (C.Fcw and F_EPU) = 0 then
    C.TrapReq := TRAP_EPU;
end;

{ MSET, MRES, MBIT and MREQ handle the multi-micro lines, by which several
  CPUs share a resource. }
procedure OpMset(C: TCore; Op: Word; FormIdx: Word);
begin
  if C.Priv then Exit;
  C.Mo := True;
end;

procedure OpMres(C: TCore; Op: Word; FormIdx: Word);
begin
  if C.Priv then Exit;
  C.Mo := False;
end;

procedure OpMbit(C: TCore; Op: Word; FormIdx: Word);
begin
  if C.Priv then Exit;
  if C.Mi then
    C.Fcw := C.Fcw or F_S
  else
    C.Fcw := C.Fcw and not F_S;
end;

procedure OpMreq(C: TCore; Op: Word; FormIdx: Word);
begin
  if C.Priv then Exit;
  C.Mo := True;
  if C.Mi then
    C.Fcw := C.Fcw or (F_S or F_Z)
  else
    C.Fcw := C.Fcw and not (F_S or F_Z);
end;

{ DI: a 0 bit in the instruction disables that interrupt; bit 1 is
  vectored, bit 0 non-vectored. }
procedure OpDi(C: TCore; Op: Word; FormIdx: Word);
var
  I2: Integer;
begin
  if C.Priv then Exit;
  I2 := Op and 3;
  C.ChangeFcw(C.Fcw and ((I2 shl 11) or $E7FF));
end;

{ EI: a 0 bit in the instruction enables that interrupt. }
procedure OpEi(C: TCore; Op: Word; FormIdx: Word);
var
  I2: Integer;
begin
  if C.Priv then Exit;
  I2 := Op and 3;
  C.ChangeFcw(C.Fcw or (((not I2) and 3) shl 11));
end;

{ Sign extension: byte to word, word to long and long to quad. }
procedure OpExtsb(C: TCore; Op: Word; FormIdx: Word);
var
  D: Integer;
begin
  D := (Op shr 4) and 15;
  C.SetRw(D, LongWord(ShortInt(C.Rw(D) and $FF)));
end;

procedure OpExts(C: TCore; Op: Word; FormIdx: Word);
var
  D: Integer;
begin
  D := (Op shr 4) and 15;
  C.SetRl(D, LongWord(SmallInt(C.Rw((D and $E) + 1))));
end;

procedure OpExtsl(C: TCore; Op: Word; FormIdx: Word);
var
  D: Integer;
begin
  D := (Op shr 4) and 15;
  C.SetRq(D, QWord(Int64(LongInt(C.Rl((D and $C) + 2)))));
end;

{ DAB: correct the result of a byte add or subtract so that it is valid
  packed BCD. DA says which of the two it was. 6 is added to or taken from
  each digit that went past 9 or that carried. }
procedure OpDab(C: TCore; Op: Word; FormIdx: Word);
var
  D: Integer;
  R: LongWord;
  Subtract, HighFix: Boolean;
  ZsRes: LongWord;
begin
  D := (Op shr 4) and 15;
  R := C.Rb(D);
  Subtract := (C.Fcw and F_DA) <> 0;
  if ((C.Fcw and F_H) <> 0) or ((R and $0F) > $09) then
  begin
    if Subtract then
      R := R - $06
    else
      R := R + $06;
  end;
  HighFix := ((C.Fcw and F_C) <> 0) or (((R shr 4) and $0F) > $09);
  if HighFix then
  begin
    if Subtract then
      R := R - $60
    else
      R := R + $60;
  end;
  R := R and $FF;
  C.Fcw := C.Fcw and not (F_C or F_Z or F_S);
  ZsRes := R;
  C.Zs(ZsRes, 8, $FF);
  if HighFix then
    C.Fcw := C.Fcw or F_C;
  C.SetRb(D, R);
end;

{ ==================================================== I/O }

{ IN, OUT and their Special I/O versions. The port number is in the
  instruction or in a register. Mode tells the board which of the two I/O
  spaces is meant. }
procedure IoOp(C: TCore; Op: Word; FormIdx: Word; IsIn: Boolean; Sz: TSize;
  Special: Boolean);
var
  F: PFormRec;
  Words: TWords;
  Mode: LongWord;
  Port, V: LongWord;
  Reg: Byte;
begin
  F := @Forms[FormIdx - 1];
  if Special then
    Mode := 1
  else
    Mode := 0;
  Words.W[0] := Op; Words.N := 1;
  FetchWords(C, F^, Words);
  { Direct: the port number follows the opcode. }
  if F^.TrailCount > 0 then
  begin
    Port := C.FetchW;
    if IsIn then
      Reg := NibOf(Words, F^.DPos)
    else
      Reg := NibOf(Words, F^.SPos);
  end
  else
  begin
    { Indirect: a register holds the port number. }
    if IsIn then
    begin
      Port := C.Rw(NibOf(Words, F^.SPos));
      Reg := NibOf(Words, F^.DPos);
    end
    else
    begin
      Port := C.Rw(NibOf(Words, F^.DPos));
      Reg := NibOf(Words, F^.SPos);
    end;
  end;
  if IsIn then
  begin
    if Sz = szB then
      V := C.IoReadB(Mode, Port)
    else
      V := C.IoReadW(Mode, Port);
    Sreg(C, Sz, Reg, V);
  end
  else
  begin
    V := Greg(C, Sz, Reg);
    if Sz = szB then
      C.IoWriteB(Mode, Port, V)
    else
      C.IoWriteW(Mode, Port, V);
  end;
end;

{ All I/O is privileged; Priv requests the trap and the handler gives up. }
procedure OpIn(C: TCore; Op: Word; FormIdx: Word);
begin
  if C.Priv then Exit;
  IoOp(C, Op, FormIdx, True, szW, False);
end;

procedure OpInb(C: TCore; Op: Word; FormIdx: Word);
begin
  if C.Priv then Exit;
  IoOp(C, Op, FormIdx, True, szB, False);
end;

procedure OpOut(C: TCore; Op: Word; FormIdx: Word);
begin
  if C.Priv then Exit;
  IoOp(C, Op, FormIdx, False, szW, False);
end;

procedure OpOutb(C: TCore; Op: Word; FormIdx: Word);
begin
  if C.Priv then Exit;
  IoOp(C, Op, FormIdx, False, szB, False);
end;

procedure OpSin(C: TCore; Op: Word; FormIdx: Word);
begin
  if C.Priv then Exit;
  IoOp(C, Op, FormIdx, True, szW, True);
end;

procedure OpSinb(C: TCore; Op: Word; FormIdx: Word);
begin
  if C.Priv then Exit;
  IoOp(C, Op, FormIdx, True, szB, True);
end;

procedure OpSout(C: TCore; Op: Word; FormIdx: Word);
begin
  if C.Priv then Exit;
  IoOp(C, Op, FormIdx, False, szW, True);
end;

procedure OpSoutb(C: TCore; Op: Word; FormIdx: Word);
begin
  if C.Priv then Exit;
  IoOp(C, Op, FormIdx, False, szB, True);
end;

{ The block I/O instructions: move one element between memory and a port,
  step the memory pointer and count down. The port number does not change.
  Repetition works as described at BlockMove. }
procedure OpBlockIo(C: TCore; Op: Word; FormIdx: Word; IsIn: Boolean;
  Sz: TSize; Special, Down: Boolean);
var
  W2, Reg1, Cnt, Reg2, Cc, Mode, Step, Addr, Port, V, NewCnt: LongWord;
  PortReg, AddrReg: Byte;
begin
  if C.Priv then Exit;
  W2 := C.FetchW;
  Reg1 := (Op shr 4) and 15;
  Cnt := (W2 shr 8) and 15;
  Reg2 := (W2 shr 4) and 15;
  Cc := W2 and 15;
  if Special then
    Mode := 1
  else
    Mode := 0;
  if Sz = szW then
    Step := 2
  else
    Step := 1;
  { The first register field is the source and the one in the second word
    the destination, so the port's place depends on the direction. }
  if IsIn then
  begin
    PortReg := Reg1;
    AddrReg := Reg2;
  end
  else
  begin
    AddrReg := Reg1;
    PortReg := Reg2;
  end;
  Addr := C.AddrFromReg(AddrReg);
  Port := C.Rw(PortReg);
  if IsIn then
  begin
    if Sz = szB then
    begin
      V := C.IoReadB(Mode, Port);
      C.WrB(Addr, V);
    end
    else
    begin
      V := C.IoReadW(Mode, Port);
      C.WrW(Addr, V);
    end;
  end
  else
  begin
    if Sz = szB then
    begin
      V := C.RdB(Addr);
      C.IoWriteB(Mode, Port, V);
    end
    else
    begin
      V := C.RdW(Addr);
      C.IoWriteW(Mode, Port, V);
    end;
  end;
  if Down then
    C.SubFromAddrReg(AddrReg, Step)
  else
    C.AddToAddrReg(AddrReg, Step);
  NewCnt := (LongWord(C.Rw(Cnt)) - 1) and $FFFF;
  C.SetRw(Cnt, NewCnt);
  if NewCnt <> 0 then
  begin
    C.Fcw := C.Fcw and not F_PV;
    if (Cc and 8) = 0 then
      C.Advance(LongWord(-4));
  end
  else
    C.Fcw := C.Fcw or F_PV;
end;

{ Work out every layout's tags once, at start-up. FormTags is indexed as
  FormIdx is, one higher than Forms. }
procedure InitFormTags;
var
  I: Integer;
  T: TFormTag;
begin
  for I := Low(Forms) to High(Forms) do
  begin
    FormTags[I + 1] := [];
    for T := Low(TagText) to High(TagText) do
      if Pos(TagText[T], Forms[I].Handler) > 0 then
        Include(FormTags[I + 1], T);
    for T := Low(TagName) to High(TagName) do
      if Forms[I].Handler = TagName[T] then
        Include(FormTags[I + 1], T);
    { The third character of the name is the opcode's second hex digit, so
      "ZBA..." is a byte instruction. }
    if (Length(Forms[I].Handler) >= 3) and (Forms[I].Handler[3] = 'A') then
      Include(FormTags[I + 1], ftByteBlock);
  end;
end;

initialization
  InitFormTags;
end.

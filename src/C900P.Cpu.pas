{$mode objfpc}{$H+}{$B+}
unit C900P.Cpu;

{ Z8001 step/dispatch (spec 01 section 5; ports the step() of
  c900/cpu/z8001_native.py). Dispatch: case on the fetched opcode word
  via the generated OpMnem table; unported families raise EMachineError
  (visible error, never a guessed value).
}

interface

uses
  C900P.Cpu.K, C900P.Cpu.Ops;

{ Run one instruction, or take one interrupt, on C. }
procedure Step(C: TCore);
{ Diagnostic: print the last user-mode instructions run. Only has data when
  C900_TRAPLOG is set. }
procedure DumpUserRing;
{ Run N steps of the bare CPU. A full machine uses TBoard.Run, which also
  services the devices. }
procedure Run(C: TCore; N: LongWord);
{ True if the dispatcher handles family M; the tests use it to check that
  nothing is missing. }
function IsPorted(M: TMnem): Boolean;

implementation

uses SysUtils;

{ Trap logging, switched on by the environment variable C900_TRAPLOG: 1
  logs traps other than system calls, 2 adds system calls, and 3 adds
  returns to user mode. GTrapLog caches the setting; -1 means it has not
  been read yet. }
var
  GTrapLog: Integer = -1;
  { A ring of the last 64 user-mode instructions: PC, opcode and registers
    before each. GRingN counts all entries ever made, so its low six bits
    are the next slot. }
  GRingPc: array[0..63] of LongWord;
  GRingOp: array[0..63] of Word;
  GRingR: array[0..63, 0..15] of Word;
  GRingN: LongWord = 0;

{ Print up to the last 40 entries, oldest first. }
procedure DumpUserRing;
var
  I, K, J: Integer;
  S: string;
begin
  if GTrapLog <= 0 then Exit;
  for I := 39 downto 0 do
  begin
    { Fewer than I + 1 instructions have been recorded. }
    if GRingN < LongWord(I + 1) then Continue;
    K := (GRingN - 1 - LongWord(I)) and 63;
    S := Format('[ring] pc=%06x op=%04x', [GRingPc[K], GRingOp[K]]);
    for J := 0 to 15 do
      S := S + Format(' %04x', [GRingR[K, J]]);
    WriteLn(StdErr, S);
  end;
end;

{ Log the instruction just run, if it is of interest. Start is its address,
  Op its opcode word and M its family. Segment traps are logged only for
  user mode, where they are the interesting ones. }
procedure TrapLog(C: TCore; Start: LongWord; Op: Word; M: TMnem);
begin
  { First call: read the setting. }
  if GTrapLog < 0 then
    if GetEnvironmentVariable('C900_TRAPLOG') <> '' then GTrapLog := StrToIntDef(GetEnvironmentVariable('C900_TRAPLOG'), 1) else GTrapLog := 0;
  if GTrapLog = 0 then Exit;
  if (C.TrapReq = TRAP_SEGMENT) and not C.SysMode then
    WriteLn(StdErr, Format('[traplog] step=%d SEGTRAP pc=%06x op=%04x tag=%04x fcw=%04x',
      [C.StepCount, Start, Op, C.TrapTag, C.Fcw]))
  else if (C.TrapReq <> 0) and (C.TrapReq <> TRAP_SEGMENT) and
     ((C.TrapReq <> TRAP_SYSCALL) or (GTrapLog > 1)) then
    WriteLn(StdErr, Format('[traplog] step=%d trap=%d pc=%06x op=%04x fcw=%04x r15=%04x',
      [C.StepCount, C.TrapReq, Start, Op, C.Fcw, C.Rw(15)]))
  else if (GTrapLog > 2) and (M = mnIret) and not C.SysMode then
    WriteLn(StdErr, Format('[traplog] step=%d iret-to-user pc=%06x fcw=%04x',
      [C.StepCount, C.Pc, C.Fcw]));
end;

{ One step of the machine, in the order the hardware uses: interrupt, then
  pending trap, then an instruction. A trap raised by this instruction is
  therefore delivered on the next step. }
procedure Step(C: TCore);
var
  Op: Word;
  M: TMnem;
  Start: LongWord;
begin
  C.ViTaken := False;
  { An enabled interrupt is taken first and uses up the whole step. It also
    ends a HALT. A pending trap holds it off. }
  if C.ViLine and ((C.Fcw and F_VIE) <> 0) and (C.TrapReq = 0) then
  begin
    C.DeliverVI;
    C.Halt := False;
    Inc(C.StepCount);
    Exit;
  end;
  { Halted with no interrupt: time passes, but nothing runs and StepCount
    stands still. }
  if C.Halt then
    Exit;
  if C.TrapReq <> 0 then
    { Unlike an interrupt, a trap goes on to run the first instruction of
      its handler in the same step. }
    C.DeliverTrap;
  Inc(C.StepCount);
  Start := C.Pc;
  { Record the instruction in the ring. Op is only borrowed as a loop
    counter here. }
  if (GTrapLog > 0) and not C.SysMode then
  begin
    GRingPc[GRingN and 63] := Start;
    for Op := 0 to 15 do
      GRingR[GRingN and 63, Op] := C.Rw(Op);
    GRingOp[GRingN and 63] := C.RdW(Start);
    Inc(GRingN);
  end;
  { Fetch the opcode and look up its family in the generated table. }
  Op := C.FetchW;
  M := TMnem(OpMnem[Op]);
  { No such instruction. Trap with the PC back at the opcode, so the
    handler can see it. }
  if M = mnReserved then
  begin
    C.Pc := Start;
    C.TrapReq := TRAP_RESERVED;
    C.TrapOpWord := Op;
    if GTrapLog <> 0 then TrapLog(C, Start, Op, M);
    Exit;
  end;
  { Dispatch. This is a case statement rather than a table of procedure
    pointers. Each branch passes the opcode and the number of its operand
    layout. }
  case M of
    mnAddb: OpAddb(C, Op, OpFormIdx[Op]);
    mnAdd: OpAdd(C, Op, OpFormIdx[Op]);
    mnAddl: OpAddl(C, Op, OpFormIdx[Op]);
    mnAdcb: OpAdcb(C, Op, OpFormIdx[Op]);
    mnAdc: OpAdc(C, Op, OpFormIdx[Op]);
    mnSubb: OpSubb(C, Op, OpFormIdx[Op]);
    mnSub: OpSub(C, Op, OpFormIdx[Op]);
    mnSubl: OpSubl(C, Op, OpFormIdx[Op]);
    mnSbcb: OpSbcb(C, Op, OpFormIdx[Op]);
    mnSbc: OpSbc(C, Op, OpFormIdx[Op]);
    mnCpb: OpCpb(C, Op, OpFormIdx[Op]);
    mnCp: OpCp(C, Op, OpFormIdx[Op]);
    mnCpl: OpCpl(C, Op, OpFormIdx[Op]);
    mnAndb: OpAndb(C, Op, OpFormIdx[Op]);
    mnAnd: OpAnd(C, Op, OpFormIdx[Op]);
    mnOrb: OpOrb(C, Op, OpFormIdx[Op]);
    mnOr: OpOr(C, Op, OpFormIdx[Op]);
    mnXorb: OpXorb(C, Op, OpFormIdx[Op]);
    mnXor: OpXor(C, Op, OpFormIdx[Op]);
    mnIncb: OpIncb(C, Op, OpFormIdx[Op]);
    mnInc: OpInc(C, Op, OpFormIdx[Op]);
    mnDecb: OpDecb(C, Op, OpFormIdx[Op]);
    mnDec: OpDec(C, Op, OpFormIdx[Op]);
    mnBitb: OpBitb(C, Op, OpFormIdx[Op]);
    mnBit: OpBit(C, Op, OpFormIdx[Op]);
    mnResb: OpResb(C, Op, OpFormIdx[Op]);
    mnRes: OpRes(C, Op, OpFormIdx[Op]);
    mnSetb: OpSetb(C, Op, OpFormIdx[Op]);
    mnSet: OpSet(C, Op, OpFormIdx[Op]);
    mnNegb: OpNegb(C, Op, OpFormIdx[Op]);
    mnNeg: OpNeg(C, Op, OpFormIdx[Op]);
    mnComb: OpComb(C, Op, OpFormIdx[Op]);
    mnCom: OpCom(C, Op, OpFormIdx[Op]);
    mnClrb: OpClrb(C, Op, OpFormIdx[Op]);
    mnClr: OpClr(C, Op, OpFormIdx[Op]);
    mnTestb: OpTestb(C, Op, OpFormIdx[Op]);
    mnTest: OpTest(C, Op, OpFormIdx[Op]);
    mnTestl: OpTestl(C, Op, OpFormIdx[Op]);
    mnTsetb: OpTsetb(C, Op, OpFormIdx[Op]);
    mnTset: OpTset(C, Op, OpFormIdx[Op]);
    mnLdb: OpLdb(C, Op, OpFormIdx[Op]);
    mnLd: OpLd(C, Op, OpFormIdx[Op]);
    mnLdl: OpLdl(C, Op, OpFormIdx[Op]);
    mnLdk: OpLdk(C, Op, OpFormIdx[Op]);
    mnLdar: OpLdar(C, Op, OpFormIdx[Op]);
    mnLdr: OpLdr(C, Op, OpFormIdx[Op]);
    mnLdrb: OpLdrb(C, Op, OpFormIdx[Op]);
    mnLdrl: OpLdrl(C, Op, OpFormIdx[Op]);
    mnLda: OpLda(C, Op, OpFormIdx[Op]);
    mnLdm: OpLdm(C, Op, OpFormIdx[Op]);
    mnEx: OpEx(C, Op, OpFormIdx[Op]);
    mnExb: OpExb(C, Op, OpFormIdx[Op]);
    mnPush: OpPush(C, Op, OpFormIdx[Op]);
    mnPushl: OpPushl(C, Op, OpFormIdx[Op]);
    mnPop: OpPop(C, Op, OpFormIdx[Op]);
    mnPopl: OpPopl(C, Op, OpFormIdx[Op]);
    mnMult: OpMult(C, Op, OpFormIdx[Op]);
    mnMultl: OpMultl(C, Op, OpFormIdx[Op]);
    mnDiv: OpDiv(C, Op, OpFormIdx[Op]);
    mnDivl: OpDivl(C, Op, OpFormIdx[Op]);
    mnSllb: OpSllb(C, Op, OpFormIdx[Op]);
    mnSlab: OpSlab(C, Op, OpFormIdx[Op]);
    mnSll: OpSll(C, Op, OpFormIdx[Op]);
    mnSla: OpSla(C, Op, OpFormIdx[Op]);
    mnSlll: OpSlll(C, Op, OpFormIdx[Op]);
    mnSlal: OpSlal(C, Op, OpFormIdx[Op]);
    mnSdab: OpSdab(C, Op, OpFormIdx[Op]);
    mnSdlb: OpSdlb(C, Op, OpFormIdx[Op]);
    mnSda: OpSda(C, Op, OpFormIdx[Op]);
    mnSdl: OpSdl(C, Op, OpFormIdx[Op]);
    mnSdal: OpSdal(C, Op, OpFormIdx[Op]);
    mnSdll: OpSdll(C, Op, OpFormIdx[Op]);
    mnRlb: OpRlb(C, Op, OpFormIdx[Op]);
    mnRl: OpRl(C, Op, OpFormIdx[Op]);
    mnRlcb: OpRlcb(C, Op, OpFormIdx[Op]);
    mnRlc: OpRlc(C, Op, OpFormIdx[Op]);
    mnRrb: OpRrb(C, Op, OpFormIdx[Op]);
    mnRr: OpRr(C, Op, OpFormIdx[Op]);
    mnRrcb: OpRrcb(C, Op, OpFormIdx[Op]);
    mnRrc: OpRrc(C, Op, OpFormIdx[Op]);
    mnRldb: OpRldb(C, Op, OpFormIdx[Op]);
    mnRrdb: OpRrdb(C, Op, OpFormIdx[Op]);
    mnJr: OpJr(C, Op, OpFormIdx[Op]);
    mnDjnz: OpDjnz(C, Op, OpFormIdx[Op]);
    mnDbjnz: OpDbjnz(C, Op, OpFormIdx[Op]);
    mnCalr: OpCalr(C, Op, OpFormIdx[Op]);
    mnJp: OpJp(C, Op, OpFormIdx[Op]);
    mnCall: OpCall(C, Op, OpFormIdx[Op]);
    mnRet: OpRet(C, Op, OpFormIdx[Op]);
    mnIret: OpIret(C, Op, OpFormIdx[Op]);
    mnHalt: OpHalt(C, Op, OpFormIdx[Op]);
    mnNop: OpNop(C, Op, OpFormIdx[Op]);
    mnSc: OpSc(C, Op, OpFormIdx[Op]);
    mnBpt: OpBpt(C, Op, OpFormIdx[Op]);
    mnLdi: OpLdi(C, Op, OpFormIdx[Op]);
    mnLdd: OpLdd(C, Op, OpFormIdx[Op]);
    mnLdib: OpLdib(C, Op, OpFormIdx[Op]);
    mnLddb: OpLddb(C, Op, OpFormIdx[Op]);
    mnCpi: OpCpi(C, Op, OpFormIdx[Op]);
    mnCpir: OpCpir(C, Op, OpFormIdx[Op]);
    mnCpd: OpCpd(C, Op, OpFormIdx[Op]);
    mnCpdr: OpCpdr(C, Op, OpFormIdx[Op]);
    mnCpib: OpCpib(C, Op, OpFormIdx[Op]);
    mnCpirb: OpCpirb(C, Op, OpFormIdx[Op]);
    mnCpdb: OpCpdb(C, Op, OpFormIdx[Op]);
    mnCpdrb: OpCpdrb(C, Op, OpFormIdx[Op]);
    mnCpsi: OpCpsi(C, Op, OpFormIdx[Op]);
    mnCpsir: OpCpsir(C, Op, OpFormIdx[Op]);
    mnCpsd: OpCpsd(C, Op, OpFormIdx[Op]);
    mnCpsdr: OpCpsdr(C, Op, OpFormIdx[Op]);
    mnCpsib: OpCpsib(C, Op, OpFormIdx[Op]);
    mnCpsirb: OpCpsirb(C, Op, OpFormIdx[Op]);
    mnCpsdb: OpCpsdb(C, Op, OpFormIdx[Op]);
    mnCpsdrb: OpCpsdrb(C, Op, OpFormIdx[Op]);
    mnTrib: OpTrib(C, Op, OpFormIdx[Op]);
    mnTrirb: OpTrirb(C, Op, OpFormIdx[Op]);
    mnTrdb: OpTrdb(C, Op, OpFormIdx[Op]);
    mnTrdrb: OpTrdrb(C, Op, OpFormIdx[Op]);
    mnTrtib: OpTrtib(C, Op, OpFormIdx[Op]);
    mnTrtirb: OpTrtirb(C, Op, OpFormIdx[Op]);
    mnTrtdb: OpTrtdb(C, Op, OpFormIdx[Op]);
    mnTrtdrb: OpTrtdrb(C, Op, OpFormIdx[Op]);
    mnTcc: OpTcc(C, Op, OpFormIdx[Op]);
    mnTccb: OpTccb(C, Op, OpFormIdx[Op]);
    mnSetflg: OpSetflg(C, Op, OpFormIdx[Op]);
    mnResflg: OpResflg(C, Op, OpFormIdx[Op]);
    mnComflg: OpComflg(C, Op, OpFormIdx[Op]);
    mnLdctl: OpLdctl(C, Op, OpFormIdx[Op]);
    mnLdctlb: OpLdctlb(C, Op, OpFormIdx[Op]);
    mnLdps: OpLdps(C, Op, OpFormIdx[Op]);
    { All the EPU opcode ranges do the same. }
    mnExt0e, mnExt0f, mnExt8e, mnExt8f, mnExtended: OpExt(C, Op, OpFormIdx[Op]);
    mnMset: OpMset(C, Op, OpFormIdx[Op]);
    mnMres: OpMres(C, Op, OpFormIdx[Op]);
    mnMbit: OpMbit(C, Op, OpFormIdx[Op]);
    mnMreq: OpMreq(C, Op, OpFormIdx[Op]);
    mnDi: OpDi(C, Op, OpFormIdx[Op]);
    mnEi: OpEi(C, Op, OpFormIdx[Op]);
    mnExtsb: OpExtsb(C, Op, OpFormIdx[Op]);
    mnExts: OpExts(C, Op, OpFormIdx[Op]);
    mnExtsl: OpExtsl(C, Op, OpFormIdx[Op]);
    mnDab: OpDab(C, Op, OpFormIdx[Op]);
    mnIn: OpIn(C, Op, OpFormIdx[Op]);
    mnInb: OpInb(C, Op, OpFormIdx[Op]);
    mnOut: OpOut(C, Op, OpFormIdx[Op]);
    mnOutb: OpOutb(C, Op, OpFormIdx[Op]);
    mnSin: OpSin(C, Op, OpFormIdx[Op]);
    mnSinb: OpSinb(C, Op, OpFormIdx[Op]);
    mnSout: OpSout(C, Op, OpFormIdx[Op]);
    mnSoutb: OpSoutb(C, Op, OpFormIdx[Op]);
    { The block I/O families share one routine. Its last four arguments
      are: is it input, the operand size, Special I/O or standard, and
      whether the memory address counts down. }
    mnInib: OpBlockIo(C, Op, OpFormIdx[Op], True, szB, False, False);
    mnSinib: OpBlockIo(C, Op, OpFormIdx[Op], True, szB, True, False);
    mnOutib: OpBlockIo(C, Op, OpFormIdx[Op], False, szB, False, False);
    mnSoutib: OpBlockIo(C, Op, OpFormIdx[Op], False, szB, True, False);
    mnIndb: OpBlockIo(C, Op, OpFormIdx[Op], True, szB, False, True);
    mnSindb: OpBlockIo(C, Op, OpFormIdx[Op], True, szB, True, True);
    mnOutdb: OpBlockIo(C, Op, OpFormIdx[Op], False, szB, False, True);
    mnSoutdb: OpBlockIo(C, Op, OpFormIdx[Op], False, szB, True, True);
    mnIni: OpBlockIo(C, Op, OpFormIdx[Op], True, szW, False, False);
    mnSini: OpBlockIo(C, Op, OpFormIdx[Op], True, szW, True, False);
    mnOuti: OpBlockIo(C, Op, OpFormIdx[Op], False, szW, False, False);
    mnSouti: OpBlockIo(C, Op, OpFormIdx[Op], False, szW, True, False);
    mnInd: OpBlockIo(C, Op, OpFormIdx[Op], True, szW, False, True);
    mnSind: OpBlockIo(C, Op, OpFormIdx[Op], True, szW, True, True);
    mnOutd: OpBlockIo(C, Op, OpFormIdx[Op], False, szW, False, True);
    mnSoutd: OpBlockIo(C, Op, OpFormIdx[Op], False, szW, True, True);
  else
    raise EMachineError.CreateFmt(
      'unimplemented family %d at %06x (op %04x)',
      [Ord(M), Start, Op]);
  end;
  { A refused privileged instruction reports its own address, not the one
    after it. }
  if C.TrapReq = TRAP_PRIVILEGED then
    C.Pc := Start;
  if GTrapLog <> 0 then TrapLog(C, Start, Op, M);
  { Keep the opcode for the trap handler. A segment trap carries the MMU's
    word instead. }
  if (C.TrapReq <> 0) and (C.TrapReq <> TRAP_SEGMENT) then
    C.TrapOpWord := Op;
end;

procedure Run(C: TCore; N: LongWord);
var
  I: LongWord;
begin
  for I := 1 to N do
    Step(C);
end;

function IsPorted(M: TMnem): Boolean;
begin
  { This list has to be kept in step with the case statement in Step. }
  case M of
    mnAddb, mnAdd, mnAddl, mnAdcb, mnAdc, mnSubb, mnSub, mnSubl,
    mnSbcb, mnSbc, mnCpb, mnCp, mnCpl, mnAndb, mnAnd, mnOrb, mnOr,
    mnXorb, mnXor, mnIncb, mnInc, mnDecb, mnDec, mnBitb, mnBit,
    mnResb, mnRes, mnSetb, mnSet, mnNegb, mnNeg, mnComb, mnCom,
    mnClrb, mnClr, mnTestb, mnTest, mnTestl, mnTsetb, mnTset,
    mnLdb, mnLd, mnLdl, mnLdk, mnLdar, mnLdr, mnLdrb, mnLdrl,
    mnLda, mnLdm, mnEx, mnExb, mnPush, mnPushl, mnPop, mnPopl,
    mnMult, mnMultl, mnDiv, mnDivl, mnSllb, mnSlab, mnSll, mnSla,
    mnSlll, mnSlal, mnSdab, mnSdlb, mnSda, mnSdl, mnSdal, mnSdll,
    mnRlb, mnRl, mnRlcb, mnRlc, mnRrb, mnRr, mnRrcb, mnRrc,
    mnRldb, mnRrdb, mnJr, mnDjnz, mnDbjnz, mnCalr, mnJp, mnCall,
    mnRet, mnIret, mnHalt, mnNop, mnSc, mnBpt,
    mnLdi, mnLdd, mnLdib, mnLddb, mnCpi, mnCpir, mnCpd, mnCpdr,
    mnCpib, mnCpirb, mnCpdb, mnCpdrb, mnCpsi, mnCpsir, mnCpsd,
    mnCpsdr, mnCpsib, mnCpsirb, mnCpsdb, mnCpsdrb,
    mnTrib, mnTrirb, mnTrdb, mnTrdrb, mnTrtib, mnTrtirb, mnTrtdb,
    mnTrtdrb, mnTcc, mnTccb, mnSetflg, mnResflg, mnComflg,
    mnLdctl, mnLdctlb, mnLdps,
    mnExt0e, mnExt0f, mnExt8e, mnExt8f, mnExtended,
    mnMset, mnMres, mnMbit, mnMreq, mnDi, mnEi,
    mnExtsb, mnExts, mnExtsl, mnDab,
    mnIn, mnInb, mnOut, mnOutb, mnSin, mnSinb, mnSout, mnSoutb,
    mnInib, mnSinib, mnOutib, mnSoutib, mnIndb, mnSindb, mnOutdb,
    mnSoutdb, mnIni, mnSini, mnOuti, mnSouti, mnInd, mnSind, mnOutd,
    mnSoutd:
      Result := True;
  else
    Result := False;
  end;
end;

end.

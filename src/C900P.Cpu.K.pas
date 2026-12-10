{$mode objfpc}{$H+}{$B+}
unit C900P.Cpu.K;

{ Z8001 kernel + core record (spec 01 section 5; ports
  c900/cpu/z8001_k.py and z8001_native.py).

  Memory laws (spec 01 section 3.1) [C - reference]:
  - memory words stored big-endian
  - segmented linear = (seg and $7F) shl 16 or offset
  - physical address space 8 MB; boot ROM window $0000-$7FFF read-only
  - open bus: unpopulated memory reads $FF, I/O reads $00
  Unimplemented behaviour raises EMachineError (visible, never silent).
}

interface

uses
  SysUtils;

const
  MEM_SIZE      = 8 * 1024 * 1024;
  ROM_WINDOW    = $8000;
  OPEN_BUS_MEM  = $FF;
  FIRST_RAM_SEG = 8;
  CPU_CLOCK_HZ  = 6000000;

  { data-access translation memo: direct-mapped by logical 256-byte
    line, valid while the MMU revision epoch matches (the fetch memo is
    the single-entry sequential special case) }
  DATA_MEMO_SIZE = 1 shl 12;

  { FCW flag bits [C: c900/cpu/z8001_k.py] }
  F_C   = $0080;
  F_Z   = $0040;
  F_S   = $0020;
  F_PV  = $0010;
  F_DA  = $0008;
  F_H   = $0004;
  F_SEG = $8000;
  F_SN  = $4000;
  F_EPU = $2000;
  F_VIE = $1000;
  F_NVIE = $0800;

  FLAG_MASK4 = F_C or F_Z or F_S or F_PV;

  TRAP_RESERVED    = 1;
  TRAP_PRIVILEGED  = 2;
  TRAP_SYSCALL     = 3;
  TRAP_BREAKPOINT  = 4;
  TRAP_EPU         = 5;
  TRAP_SEGMENT     = 6;
  TRAP_VI          = 7;

  { PSA vector-table offsets (Z8001, 8-byte entries) [S: MAME z8000cpu.h
    + the C900 boot ROM's own PSA at 0x0000-0x0037] }
  PSA_RST     = $00;
  PSA_EPU     = $08;
  PSA_TRAP    = $10;
  PSA_SYSCALL = $18;
  PSA_SEGTRAP = $20;
  PSA_NMI     = $28;
  PSA_NVI     = $30;
  PSA_VI      = $38;
  VI_PERVEC   = $3C;

type
  EMachineError = class(Exception);

  TByteArray = array[0..MEM_SIZE - 1] of Byte;
  PByteArray = ^TByteArray;

  TMemXlateHook = function(Addr: LongWord; IsFetch, IsWrite: Boolean;
                           var Suppress: Boolean): LongWord of object;

  TIoReadB = function(Mode, Port: LongWord): Byte of object;
  TIoReadW = function(Mode, Port: LongWord): Word of object;
  TIoWriteB = procedure(Mode, Port: LongWord; V: Byte) of object;
  TIoWriteW = procedure(Mode, Port: LongWord; V: Word) of object;

  TMemRegion = record
    Lo, Hi: LongWord;
    Buf: PByteArray;
  end;

  TDataMemoEntry = record
    Epoch: LongWord;
    Hi: LongWord;
    Phys: LongWord;
  end;

  { Presence-aware physical memory (ports c900/board.py PhysicalMemory):
    ROM window read-only, populated RAM segments read/write, device
    regions delegate to their buffers, everything else reads OPEN_BUS
    and drops writes. }
  TPhysicalMemory = class(TObject)
  public
    Data: PByteArray;
    RomSize: LongWord;
    RamSegLo: Integer;
    RamSegHi: Integer;
    Regions: array of TMemRegion;
    { 4 KiB page -> region index map (-1 = none), rebuilt by AddRegion;
      keeps the per-access RegionAt O(1) in the step hot loop }
    PageMap: array[0..(MEM_SIZE div 4096) - 1] of Integer;
    constructor Create(AData: PByteArray);
    function RegionAt(A: LongWord): Integer; inline;
    function Populated(A: LongWord): Boolean;
    function ReadB(A: LongWord): Byte;
    function ReadW(A: LongWord): Word;
    procedure WriteB(A: LongWord; V: Byte);
    procedure WriteW(A: LongWord; V: Word);
    procedure AddRegion(Lo, Hi: LongWord; Buf: PByteArray; Size: LongWord);
  end;

  TTrailKind = (trNone, trImm8, trImm16, trImm32, trAddr);

  { Precomputed MAME handler-name form (ports z8001_k.Form) }
  TFormRec = record
    Handler: string[56];
    HasD: Boolean; DPos: Byte; DIsN: Boolean;
    HasS: Boolean; SPos: Byte; SIsN: Boolean;
    CPos: Byte; HasC: Boolean;
    Trail: array[0..2] of TTrailKind;
    TrailCount: Byte;
    MaxNib: Byte;
    HasXxxx: Boolean;
    HasImmTok: Boolean;
  end;

{$i opmap.inc}

type
  TCore = class(TObject)
  public
    Mem: PByteArray;
    Regs: array[0..15] of Word;
    Fcw: Word;
    Pc: LongWord;
    PcB15: Byte;
    AddrB15: Byte;
    Refresh: Word;
    PsapSeg: Word;
    PsapOff: Word;
    NspSeg: Word;
    NspOff: Word;
    Halt: Boolean;
    Trace: Boolean;
    TrapReq: Integer;
    TrapTag: Word;
    TrapOpWord: Word;
    ViLine: Boolean;
    ViVector: Byte;
    ViTaken: Boolean;
    Mo: Boolean;
    Mi: Boolean;
    LastTrap: Integer;
    MemXlate: TMemXlateHook;
    XlateEpoch: ^LongWord;
    FcEpoch: LongWord;
    FcHi: LongWord;
    FcPhys: LongWord;
    DataMemo: array[0..DATA_MEMO_SIZE - 1] of TDataMemoEntry;
    { translation memos (fetch + data) skip the MMU's A_REF/A_CHG latching
      on hits. Default False = strict-oracle behaviour: every access
      latches through TZ8010.Translate (fidelity first). Set True (or env
      C900P_FAST_XLATE=1) for the memoised fast path, at some speed gain
      and loss of REF/CHG latching on cache hits. }
    MemoXlate: Boolean;
    Phys: TPhysicalMemory;
    FIoReadB: TIoReadB;
    FIoReadW: TIoReadW;
    FIoWriteB: TIoWriteB;
    FIoWriteW: TIoWriteW;
    StepCount: LongWord;

    constructor Create;
    destructor Destroy; override;

    { registers }
    function Rb(N: Integer): Byte inline;
    procedure SetRb(N: Integer; V: Byte) inline;
    function Rw(N: Integer): Word inline;
    procedure SetRw(N: Integer; V: Word) inline;
    function Rl(N: Integer): LongWord inline;
    procedure SetRl(N: Integer; V: LongWord) inline;
    function Rq(N: Integer): QWord;
    procedure SetRq(N: Integer; V: QWord);
    function SegMode: Boolean; inline;
    function SysMode: Boolean; inline;

    { memory }
    function Adj(Addr: LongWord): LongWord inline;
    function Xlate(Addr: LongWord; IsFetch, IsWrite: Boolean;
                   out Suppress: Boolean): LongWord;
    function RdB(Addr: LongWord): Byte inline;
    function RdW(Addr: LongWord): Word inline;
    function RdL(Addr: LongWord): LongWord;
    procedure WrB(Addr: LongWord; V: Byte) inline;
    procedure WrW(Addr: LongWord; V: Word) inline;
    procedure WrL(Addr: LongWord; V: LongWord);
    class function AddrAdd(Addr, D: LongWord): LongWord; static inline;
    class function AddrSub(Addr, D: LongWord): LongWord; static inline;
    function AddrFromReg(Reg: Integer): LongWord inline;
    procedure AddrToReg(Reg: Integer; Addr: LongWord);
    procedure AddToAddrReg(Reg: Integer; D: LongWord) inline;
    procedure SubFromAddrReg(Reg: Integer; D: LongWord) inline;
    function SpReg: Integer inline;

    { code fetch / pc }
    procedure Advance(N: LongWord = 2); inline;
    function FetchW: Word inline;
    function FetchAddr: LongWord;
    procedure SetPc(Addr: LongWord);
    procedure SetPcLong(SegAddr: LongWord);
    procedure SetPcReg(Reg: Integer);
    procedure SetPcAddr(Addr: LongWord);
    function MakeSegPc(Addr: LongWord): LongWord;

    { conditions }
    function Cc(N: Integer): Boolean inline;

    { flag kernels }
    procedure Zs(var Res: LongWord; Bits: Integer; Mask: LongWord) inline;
    procedure Zsp(Res: Byte) inline;
    function KAdd(D, V, Mask: LongWord; Bits: Integer; ByteOp: Boolean;
                  Cin: LongWord = 0): LongWord;
    function KSub(D, V, Mask: LongWord; Bits: Integer; ByteOp: Boolean;
                  Cin: LongWord = 0): LongWord;
    function KLogic(Res, Mask: LongWord; Bits: Integer; ByteOp: Boolean): LongWord inline;
    function KInc(D, V, Mask: LongWord; Bits: Integer): LongWord;
    function KDec(D, V, Mask: LongWord; Bits: Integer): LongWord;
    function KNeg(D, Mask: LongWord; Bits: Integer): LongWord;
    procedure KTest(Res, Mask: LongWord; Bits: Integer; ByteOp: Boolean);

    { stack }
    procedure PushW(V: Word);
    function PopW: Word;
    procedure PushL(V: LongWord);
    function PopL: LongWord;
    procedure PushPC;

    { fcw / traps }
    procedure ChangeFcw(NewFcw: Word);
    function PsaBase: LongWord;
    function PsaPC(Entry: LongWord): LongWord;
    procedure DeliverTrap;
    procedure RequestSegmentTrap(AckWord: Word);
    procedure RequestVI(Vector: Byte);
    procedure DeliverVI;
    function Priv: Boolean;
    procedure Reset;

    { I/O hooks (board wires these in M2+; defaults: read 0, write drop) }
    function IoReadB(Mode, Port: LongWord): Byte;
    function IoReadW(Mode, Port: LongWord): Word;
    procedure IoWriteB(Mode, Port: LongWord; V: Byte);
    procedure IoWriteW(Mode, Port: LongWord; V: Word);
    function DefIoReadB(Mode, Port: LongWord): Byte;
    function DefIoReadW(Mode, Port: LongWord): Word;
    procedure DefIoWriteB(Mode, Port: LongWord; V: Byte);
    procedure DefIoWriteW(Mode, Port: LongWord; V: Word);
  end;

implementation

function ParityEven(V: Byte): Boolean;
var
  B: Integer;
  Cnt: Integer;
begin
  Cnt := 0;
  for B := 0 to 7 do
    if (V and (1 shl B)) <> 0 then
      Inc(Cnt);
  Result := (Cnt mod 2) = 0;
end;

constructor TCore.Create;
var
  I: Integer;
begin
  inherited Create;
  New(Mem);
  FillChar(Mem^, MEM_SIZE, 0);
  Fcw := F_SEG or F_SN;
  Pc := 0;
  Mi := True;
  MemXlate := nil;
  XlateEpoch := nil;
  FcEpoch := 0;
  FcHi := $FFFFFFFF;
  FcPhys := 0;
  MemoXlate := GetEnvironmentVariable('C900P_FAST_XLATE') = '1';
  FillChar(DataMemo, SizeOf(DataMemo), 0);
  DataMemo[0].Hi := $FFFFFFFF; { any single entry suffices to poison; do all }
  for I := 0 to DATA_MEMO_SIZE - 1 do
    DataMemo[I].Hi := $FFFFFFFF;
  FIoReadB := @DefIoReadB;
  FIoReadW := @DefIoReadW;
  FIoWriteB := @DefIoWriteB;
  FIoWriteW := @DefIoWriteW;
  Phys := nil;
end;

destructor TCore.Destroy;
begin
  if Mem <> nil then
    Dispose(Mem);
  inherited Destroy;
end;

function TCore.Rb(N: Integer): Byte;
var
  R: Integer;
begin
  N := N and 15;
  R := N and 7;
  if N < 8 then
    Result := (Regs[R] shr 8) and $FF
  else
    Result := Regs[R] and $FF;
end;

procedure TCore.SetRb(N: Integer; V: Byte);
var
  R: Integer;
begin
  N := N and 15;
  R := N and 7;
  V := V and $FF;
  if N < 8 then
    Regs[R] := (Regs[R] and $00FF) or (Word(V) shl 8)
  else
    Regs[R] := (Regs[R] and $FF00) or V;
end;

function TCore.Rw(N: Integer): Word;
begin
  Result := Regs[N and 15];
end;

procedure TCore.SetRw(N: Integer; V: Word);
begin
  Regs[N and 15] := V and $FFFF;
end;

function TCore.Rl(N: Integer): LongWord;
begin
  N := N and $E;
  Result := (LongWord(Regs[N]) shl 16) or Regs[N + 1];
end;

procedure TCore.SetRl(N: Integer; V: LongWord);
begin
  N := N and $E;
  Regs[N] := (V shr 16) and $FFFF;
  Regs[N + 1] := V and $FFFF;
end;

function TCore.Rq(N: Integer): QWord;
begin
  N := N and $C;
  Result := (QWord(Regs[N]) shl 48) or (QWord(Regs[N + 1]) shl 32) or
            (QWord(Regs[N + 2]) shl 16) or QWord(Regs[N + 3]);
end;

procedure TCore.SetRq(N: Integer; V: QWord);
var
  I: Integer;
begin
  N := N and $C;
  for I := 0 to 3 do
    Regs[N + I] := (V shr (48 - 16 * I)) and $FFFF;
end;

function TCore.SegMode: Boolean;
begin
  Result := (Fcw and F_SEG) <> 0;
end;

function TCore.SysMode: Boolean;
begin
  Result := (Fcw and F_SN) <> 0;
end;

function TCore.Adj(Addr: LongWord): LongWord;
var
  A: LongWord;
begin
  A := Addr and $7FFFFF;
  if not SegMode then
    Result := ((A and $FFFF) or (Pc and $7F0000)) and $7FFFFF
  else
    Result := A;
end;

function TCore.Xlate(Addr: LongWord; IsFetch, IsWrite: Boolean;
  out Suppress: Boolean): LongWord;
var
  E: ^TDataMemoEntry;
begin
  { fetch-translation memo: instruction fetches are sequential and the
    MMU revision (epoch) changes on any descriptor/mode write, so a hit
    on the same 256-byte line at the same epoch is the same mapping.
    Memoized fetches skip the REF bookkeeping inside Translate; all
    gates observe console/command-log/HALT-pc, not Desc.Attr. }
  if IsFetch and (not IsWrite) and MemoXlate and (XlateEpoch <> nil) then
    if (FcEpoch = XlateEpoch^) and ((Addr shr 8) = FcHi) then
    begin
      Suppress := False;
      Result := (FcPhys and $FFFF00) or (Addr and $FF);
      Exit;
    end;
  if (not IsFetch) and MemoXlate and (XlateEpoch <> nil) then
    if (DataMemo[(Addr shr 8) and (DATA_MEMO_SIZE - 1)].Epoch = XlateEpoch^) and
       (DataMemo[(Addr shr 8) and (DATA_MEMO_SIZE - 1)].Hi = (Addr shr 8)) then
    begin
      Suppress := False;
      Result := (DataMemo[(Addr shr 8) and (DATA_MEMO_SIZE - 1)].Phys and
                 $FFFF00) or (Addr and $FF);
      Exit;
    end;
  if MemXlate = nil then
  begin
    Suppress := False;
    Result := Addr;
  end
  else
    Result := MemXlate(Addr, IsFetch, IsWrite, Suppress);
  if IsFetch and (not IsWrite) and (not Suppress) and MemoXlate and
     (XlateEpoch <> nil) then
  begin
    FcEpoch := XlateEpoch^;
    FcHi := Addr shr 8;
    FcPhys := Result;
  end;
  if (not IsFetch) and (not Suppress) and MemoXlate and (XlateEpoch <> nil) then
  begin
    E := @DataMemo[(Addr shr 8) and (DATA_MEMO_SIZE - 1)];
    E^.Epoch := XlateEpoch^;
    E^.Hi := Addr shr 8;
    E^.Phys := Result;
  end;
  { note: {$B+} is on, so nil-checks must be nested, not chained }
end;

function TCore.RdB(Addr: LongWord): Byte;
var
  A: LongWord;
  Sup: Boolean;
begin
  A := Xlate(Adj(Addr), False, False, Sup);
  if Sup then
    Result := 0
  else if Phys <> nil then
    Result := Phys.ReadB(A)
  else
    Result := Mem^[A];
end;

function TCore.RdW(Addr: LongWord): Word;
var
  A: LongWord;
  Sup: Boolean;
begin
  A := Xlate(Adj(Addr), False, False, Sup);
  A := A and $7FFFFE;
  if Sup then
    Result := 0
  else if Phys <> nil then
    Result := Phys.ReadW(A)
  else
    Result := (Word(Mem^[A]) shl 8) or Mem^[A + 1];
end;

function TCore.RdL(Addr: LongWord): LongWord;
begin
  Result := (LongWord(RdW(Addr)) shl 16) or RdW(AddrAdd(Addr, 2));
end;

procedure TCore.WrB(Addr: LongWord; V: Byte);
var
  A: LongWord;
  Sup: Boolean;
begin
  A := Xlate(Adj(Addr), False, True, Sup);
  if not Sup then
  begin
    if Phys <> nil then
      Phys.WriteB(A, V and $FF)
    else
      Mem^[A] := V and $FF;
  end;
end;

procedure TCore.WrW(Addr: LongWord; V: Word);
var
  A: LongWord;
  Sup: Boolean;
begin
  A := Xlate(Adj(Addr), False, True, Sup);
  V := V and $FFFF;
  if not Sup then
  begin
    A := A and $7FFFFE;
    if Phys <> nil then
      Phys.WriteW(A, V)
    else
    begin
      Mem^[A] := V shr 8;
      Mem^[A + 1] := V and $FF;
    end;
  end;
end;

procedure TCore.WrL(Addr: LongWord; V: LongWord);
begin
  WrW(Addr, (V shr 16) and $FFFF);
  WrW(AddrAdd(Addr, 2), V and $FFFF);
end;

class function TCore.AddrAdd(Addr, D: LongWord): LongWord;
begin
  Result := (Addr and $FFFF0000) or ((Addr + D) and $FFFF);
end;

class function TCore.AddrSub(Addr, D: LongWord): LongWord;
begin
  Result := (Addr and $FFFF0000) or ((Addr - D) and $FFFF);
end;

function TCore.AddrFromReg(Reg: Integer): LongWord;
var
  A: LongWord;
begin
  if SegMode then
  begin
    A := Rl(Reg);
    Result := ((A and $7F000000) shr 8) or (A and $FFFF);
  end
  else
    Result := Rw(Reg);
end;

procedure TCore.AddrToReg(Reg: Integer; Addr: LongWord);
begin
  if SegMode then
  begin
    SetRw(Reg and $E, (Addr and $7F0000) shr 8);
    SetRw((Reg and $E) or 1, Addr and $FFFF);
  end
  else
    SetRw(Reg, Addr);
end;

procedure TCore.AddToAddrReg(Reg: Integer; D: LongWord);
begin
  if SegMode then
    Reg := Reg or 1;
  SetRw(Reg, (Rw(Reg) + D) and $FFFF);
end;

procedure TCore.SubFromAddrReg(Reg: Integer; D: LongWord);
begin
  if SegMode then
    Reg := Reg or 1;
  SetRw(Reg, (Rw(Reg) - D) and $FFFF);
end;

function TCore.SpReg: Integer;
begin
  if SegMode then
    Result := 14
  else
    Result := 15;
end;

procedure TCore.Advance(N: LongWord);
begin
  if SegMode then
    Pc := (Pc and $FFFF0000) or ((Pc + N) and $FFFF)
  else
    Pc := (Pc + N) and $7FFFFF;
end;

function TCore.FetchW: Word;
var
  A: LongWord;
  Sup: Boolean;
begin
  { fetch-memo hit inlined (the memo in Xlate covers 62%+ of fetches;
    inlining skips the Xlate call frame on those) }
  if (XlateEpoch <> nil) then
    if (FcEpoch = XlateEpoch^) and (((Pc and $7FFFFF) shr 8) = FcHi) then
    begin
      A := (FcPhys and $FFFF00) or (Pc and $FF);
      Sup := False;
    end
    else
      A := Xlate(Pc and $7FFFFF, True, False, Sup)
  else
    A := Xlate(Pc and $7FFFFF, True, False, Sup);
  if Sup then
    Result := 0
  else if Phys <> nil then
    Result := Phys.ReadW(A)
  else
    Result := (Word(Mem^[A]) shl 8) or Mem^[A + 1];
  Advance(2);
end;

function TCore.FetchAddr: LongWord;
var
  Seg: Word;
begin
  Seg := FetchW;
  if SegMode then
  begin
    AddrB15 := (Seg shr 15) and 1;
    if (Seg and $8000) <> 0 then
      Result := ((Seg and $7F00) shl 8) or FetchW
    else
      Result := ((Seg and $7F00) shl 8) or (Seg and $FF);
  end
  else
    Result := Seg;
end;

procedure TCore.SetPc(Addr: LongWord);
begin
  if SegMode then
    Pc := Addr and $7FFFFF
  else
    Pc := (Pc and $FFFF0000) or (Addr and $FFFF);
end;

procedure TCore.SetPcLong(SegAddr: LongWord);
begin
  PcB15 := (SegAddr shr 31) and 1;
  Pc := (((SegAddr and $7F000000) shr 8) or (SegAddr and $FFFF)) and $7FFFFF;
end;

procedure TCore.SetPcReg(Reg: Integer);
begin
  if SegMode then
    SetPcLong(Rl(Reg))
  else
    SetPc(Rw(Reg));
end;

procedure TCore.SetPcAddr(Addr: LongWord);
begin
  if SegMode then
    PcB15 := AddrB15;
  SetPc(Addr);
end;

function TCore.MakeSegPc(Addr: LongWord): LongWord;
begin
  Result := ((Addr and $7F0000) shl 8) or
            (LongWord($80000000) * PcB15) or (Addr and $FFFF);
end;

function TCore.Cc(N: Integer): Boolean;
var
  C, Z, S, V: Boolean;
begin
  C := (Fcw and F_C) <> 0;
  Z := (Fcw and F_Z) <> 0;
  S := (Fcw and F_S) <> 0;
  V := (Fcw and F_PV) <> 0;
  case N and 15 of
    0: Result := False;
    1: Result := V <> S;
    2: Result := Z or (V <> S);
    3: Result := Z or C;
    4: Result := V;
    5: Result := S;
    6: Result := Z;
    7: Result := C;
    8: Result := True;
    9: Result := V = S;
    10: Result := (not Z) and (V = S);
    11: Result := (not Z) and (not C);
    12: Result := not V;
    13: Result := not S;
    14: Result := not Z;
    else Result := not C;
  end;
end;

procedure TCore.Zs(var Res: LongWord; Bits: Integer; Mask: LongWord);
begin
  Res := Res and Mask;
  if Res = 0 then
    Fcw := Fcw or F_Z
  else if (Res and (LongWord(1) shl (Bits - 1))) <> 0 then
    Fcw := Fcw or F_S;
end;

procedure TCore.Zsp(Res: Byte);
begin
  Res := Res and $FF;
  if Res = 0 then
    Fcw := Fcw or F_Z
  else if (Res and $80) <> 0 then
    Fcw := Fcw or F_S;
  if ParityEven(Res) then
    Fcw := Fcw or F_PV;
end;

function TCore.KAdd(D, V, Mask: LongWord; Bits: Integer; ByteOp: Boolean;
  Cin: LongWord): LongWord;
var
  R: QWord;
  Res: LongWord;
begin
  R := QWord(D) + QWord(V) + QWord(Cin);
  Res := LongWord(R and Mask);
  if ByteOp then
    Fcw := Fcw and not (F_C or F_Z or F_S or F_PV or F_H or F_DA)
  else
    Fcw := Fcw and not (F_C or F_Z or F_S or F_PV);
  Zs(Res, Bits, Mask);
  if R > QWord(Mask) then
    Fcw := Fcw or F_C;
  if ((not (D xor V)) and (D xor Res) and (LongWord(1) shl (Bits - 1))) <> 0 then
    Fcw := Fcw or F_PV;
  if ByteOp then
  begin
    Fcw := Fcw and not F_DA;
    if ((Res and 15) < (D and 15)) or
       (((Res and 15) = (D and 15)) and ((V and 15) <> 0) and (Cin <> 0)) then
      Fcw := Fcw or F_H;
  end;
  Result := Res;
end;

function TCore.KSub(D, V, Mask: LongWord; Bits: Integer; ByteOp: Boolean;
  Cin: LongWord): LongWord;
var
  R: Int64;
  Res: LongWord;
begin
  R := Int64(D) - Int64(V) - Int64(Cin);
  Res := LongWord(R) and Mask;
  if ByteOp then
    Fcw := Fcw and not (F_C or F_Z or F_S or F_PV or F_H or F_DA)
  else
    Fcw := Fcw and not (F_C or F_Z or F_S or F_PV);
  Zs(Res, Bits, Mask);
  if R < 0 then
    Fcw := Fcw or F_C;
  if ((D xor V) and (D xor Res) and (LongWord(1) shl (Bits - 1))) <> 0 then
    Fcw := Fcw or F_PV;
  if ByteOp then
  begin
    Fcw := Fcw or F_DA;
    if ((Res and 15) > (D and 15)) or
       (((Res and 15) = (D and 15)) and ((V and 15) <> 0) and (Cin <> 0)) then
      Fcw := Fcw or F_H;
  end;
  Result := Res;
end;

function TCore.KLogic(Res, Mask: LongWord; Bits: Integer; ByteOp: Boolean): LongWord;
var
  R: LongWord;
begin
  R := Res and Mask;
  if ByteOp then
  begin
    Fcw := Fcw and not (F_Z or F_S or F_PV);
    Zsp(Byte(R));
  end
  else
  begin
    Fcw := Fcw and not (F_Z or F_S);
    Zs(R, Bits, Mask);
  end;
  Result := R;
end;

function TCore.KInc(D, V, Mask: LongWord; Bits: Integer): LongWord;
var
  Res: LongWord;
begin
  Res := (D + V) and Mask;
  Fcw := Fcw and not (F_Z or F_S or F_PV);
  Zs(Res, Bits, Mask);
  if ((not (D xor V)) and (D xor Res) and (LongWord(1) shl (Bits - 1))) <> 0 then
    Fcw := Fcw or F_PV;
  Result := Res;
end;

function TCore.KDec(D, V, Mask: LongWord; Bits: Integer): LongWord;
var
  Res: LongWord;
begin
  Res := (D - V) and Mask;
  Fcw := Fcw and not (F_Z or F_S or F_PV);
  Zs(Res, Bits, Mask);
  if ((D xor V) and (D xor Res) and (LongWord(1) shl (Bits - 1))) <> 0 then
    Fcw := Fcw or F_PV;
  Result := Res;
end;

function TCore.KNeg(D, Mask: LongWord; Bits: Integer): LongWord;
var
  Res: LongWord;
begin
  Res := (LongWord(0) - D) and Mask;
  Fcw := Fcw and not (F_C or F_Z or F_S or F_PV);
  Zs(Res, Bits, Mask);
  if Res <> 0 then
    Fcw := Fcw or F_C;
  if Res = (Mask shr 1) + 1 then
    Fcw := Fcw or F_PV;
  Result := Res;
end;

procedure TCore.KTest(Res, Mask: LongWord; Bits: Integer; ByteOp: Boolean);
begin
  if ByteOp then
  begin
    Fcw := Fcw and not (F_Z or F_S or F_PV);
    Zsp(Byte(Res and $FF));
  end
  else
  begin
    Fcw := Fcw and not (F_Z or F_S);
    Zs(Res, Bits, Mask);
  end;
end;

procedure TCore.PushW(V: Word);
var
  Sp, Off: Integer;
begin
  Sp := SpReg;
  if SegMode then
    Off := Sp or 1
  else
    Off := Sp;
  SetRw(Off, (Rw(Off) - 2 - (Rw(Off) and 1)) and $FFFF);
  WrW(AddrFromReg(Sp), V);
end;

function TCore.PopW: Word;
var
  Sp, Off: Integer;
begin
  Sp := SpReg;
  Result := RdW(AddrFromReg(Sp));
  if SegMode then
    Off := Sp or 1
  else
    Off := Sp;
  SetRw(Off, (Rw(Off) + 2 - (Rw(Off) and 1)) and $FFFF);
end;

procedure TCore.PushL(V: LongWord);
begin
  PushW(V and $FFFF);
  PushW((V shr 16) and $FFFF);
end;

function TCore.PopL: LongWord;
var
  Hi, Lo: Word;
begin
  Hi := PopW;
  Lo := PopW;
  Result := (LongWord(Hi) shl 16) or Lo;
end;

procedure TCore.PushPC;
begin
  if SegMode then
    PushL(MakeSegPc(Pc))
  else
    PushW(Pc);
end;

procedure TCore.ChangeFcw(NewFcw: Word);
var
  T: Word;
begin
  NewFcw := NewFcw and $FFFF;
  if ((NewFcw xor Fcw) and F_SN) <> 0 then
  begin
    T := Rw(15);
    SetRw(15, NspOff);
    NspOff := T;
  end;
  if (NewFcw and F_SN) <> 0 then
  begin
    if ((Fcw and F_SN) = 0) or (((NewFcw xor Fcw) and F_SEG) <> 0) then
    begin
      T := Rw(14);
      SetRw(14, NspSeg);
      NspSeg := T;
    end;
  end
  else if ((Fcw and F_SN) <> 0) and ((Fcw and F_SEG) <> 0) then
  begin
    T := Rw(14);
    SetRw(14, NspSeg);
    NspSeg := T;
  end;
  Fcw := NewFcw;
end;

function TCore.PsaBase: LongWord;
begin
  Result := ((PsapSeg and $7F00) shl 8) or (PsapOff and $FFFF);
end;

function TCore.PsaPC(Entry: LongWord): LongWord;
var
  PcSeg, PcOff: Word;
begin
  PcSeg := RdW(AddrAdd(Entry, 4));
  PcOff := RdW(AddrAdd(Entry, 6));
  Result := (((PcSeg and $7F00) shl 8) or (PcOff and $FFFF)) and $7FFFFF;
end;

procedure TCore.DeliverTrap;
var
  Vec: LongWord;
  Third: Word;
  OldFcw: Word;
  Entry: LongWord;
  NewFcw: Word;
  NewPc: LongWord;
begin
  case TrapReq of
    TRAP_RESERVED, TRAP_PRIVILEGED, TRAP_BREAKPOINT: Vec := PSA_TRAP;
    TRAP_SYSCALL: Vec := PSA_SYSCALL;
    TRAP_EPU: Vec := PSA_EPU;
    TRAP_SEGMENT: Vec := PSA_SEGTRAP;
  else
    raise EMachineError.Create('DeliverTrap: bad trap_req ' + IntToStr(TrapReq));
  end;
  if TrapReq = TRAP_SEGMENT then
    Third := TrapTag
  else
    Third := TrapOpWord;
  OldFcw := Fcw;
  ChangeFcw(OldFcw or F_SN or F_SEG);
  PushPC;
  PushW(OldFcw);
  PushW(Third);
  Entry := (PsaBase + Vec) and $7FFFFF;
  NewFcw := RdW(AddrAdd(Entry, 2));
  NewPc := PsaPC(Entry);
  ChangeFcw(NewFcw);
  Pc := NewPc;
  PcB15 := 0;
  LastTrap := TrapReq;
  TrapReq := 0;
  TrapTag := 0;
  TrapOpWord := 0;
end;

procedure TCore.RequestSegmentTrap(AckWord: Word);
begin
  if TrapReq = 0 then
  begin
    TrapReq := TRAP_SEGMENT;
    TrapTag := AckWord and $FFFF;
  end;
end;

procedure TCore.RequestVI(Vector: Byte);
begin
  ViLine := True;
  ViVector := Vector and $FF;
end;

procedure TCore.DeliverVI;
var
  OldFcw: Word;
  Vec: Integer;
  Base, Entry, Slot: LongWord;
  NewFcw, PcSeg, PcOff: Word;
  NewPc: LongWord;
begin
  OldFcw := Fcw;
  Vec := ViVector;
  ChangeFcw(OldFcw or F_SN or F_SEG);
  PushPC;
  PushW(OldFcw);
  PushW(Word(Vec));
  Base := PsaBase;
  Entry := (Base + PSA_VI) and $7FFFFF;
  NewFcw := RdW(AddrAdd(Entry, 2));
  if Vec = 0 then
    NewPc := PsaPC(Entry)
  else
  begin
    Slot := (Base + VI_PERVEC + 2 * Vec) and $7FFFFF;
    PcSeg := RdW(Slot);
    PcOff := RdW(AddrAdd(Slot, 2));
    NewPc := (((PcSeg and $7F00) shl 8) or (PcOff and $FFFF)) and $7FFFFF;
  end;
  ChangeFcw(NewFcw);
  Pc := NewPc;
  PcB15 := 0;
  LastTrap := TRAP_VI;
  ViTaken := True;
  ViLine := False;
end;

function TCore.Priv: Boolean;
begin
  if not SysMode then
  begin
    TrapReq := TRAP_PRIVILEGED;
    Result := True;
  end
  else
    Result := False;
end;

procedure TCore.Reset;
begin
  FillChar(Regs, SizeOf(Regs), 0);
  ChangeFcw(RdW(2));
  Pc := PsaPC(0);
  PcB15 := 0;
  Halt := False;
  TrapReq := 0;
  TrapTag := 0;
  TrapOpWord := 0;
  ViLine := False;
  ViVector := 0;
  ViTaken := False;
  LastTrap := 0;
end;

constructor TPhysicalMemory.Create(AData: PByteArray);
var
  I: Integer;
begin
  inherited Create;
  Data := AData;
  RomSize := 0;
  RamSegLo := FIRST_RAM_SEG;
  RamSegHi := FIRST_RAM_SEG - 1;
  SetLength(Regions, 0);
  for I := 0 to High(PageMap) do
    PageMap[I] := -1;
end;

function TPhysicalMemory.RegionAt(A: LongWord): Integer;
begin
  Result := PageMap[(A and $7FFFFF) shr 12];
end;

function TPhysicalMemory.Populated(A: LongWord): Boolean;
var
  Seg: LongWord;
begin
  Seg := A shr 16;
  if RegionAt(A) >= 0 then
    Exit(True);
  Result := (RamSegLo <= Integer(Seg)) and (Integer(Seg) <= RamSegHi);
end;

function TPhysicalMemory.ReadB(A: LongWord): Byte;
var
  R: Integer;
begin
  A := A and $7FFFFF;
  if A < RomSize then
    Result := Data^[A]
  else
  begin
    R := RegionAt(A);
    if R >= 0 then
      Result := Regions[R].Buf^[A - Regions[R].Lo]
    else if (RamSegLo <= Integer(A shr 16)) and
            (Integer(A shr 16) <= RamSegHi) then
      Result := Data^[A]
    else
      Result := OPEN_BUS_MEM;
  end;
end;

function TPhysicalMemory.ReadW(A: LongWord): Word;
var
  R: Integer;
begin
  A := A and $7FFFFE;
  if A < RomSize then
    Result := (Word(Data^[A]) shl 8) or Data^[A + 1]
  else
  begin
    R := RegionAt(A);
    if R >= 0 then
      Result := (Word(Regions[R].Buf^[A - Regions[R].Lo]) shl 8) or
                Regions[R].Buf^[A - Regions[R].Lo + 1]
    else if (RamSegLo <= Integer(A shr 16)) and
            (Integer(A shr 16) <= RamSegHi) then
      Result := (Word(Data^[A]) shl 8) or Data^[A + 1]
    else
      Result := (OPEN_BUS_MEM shl 8) or OPEN_BUS_MEM;
  end;
end;

procedure TPhysicalMemory.WriteB(A: LongWord; V: Byte);
var
  R: Integer;
begin
  A := A and $7FFFFF;
  if A < RomSize then
    Exit;
  R := RegionAt(A);
  if R >= 0 then
    Regions[R].Buf^[A - Regions[R].Lo] := V
  else if (RamSegLo <= Integer(A shr 16)) and
          (Integer(A shr 16) <= RamSegHi) then
    Data^[A] := V;
end;

procedure TPhysicalMemory.WriteW(A: LongWord; V: Word);
var
  R: Integer;
begin
  A := A and $7FFFFE;
  if A < RomSize then
    Exit;
  R := RegionAt(A);
  if R >= 0 then
  begin
    Regions[R].Buf^[A - Regions[R].Lo] := V shr 8;
    Regions[R].Buf^[A - Regions[R].Lo + 1] := V and $FF;
  end
  else if (RamSegLo <= Integer(A shr 16)) and
          (Integer(A shr 16) <= RamSegHi) then
  begin
    Data^[A] := V shr 8;
    Data^[A + 1] := V and $FF;
  end;
end;

procedure TPhysicalMemory.AddRegion(Lo, Hi: LongWord; Buf: PByteArray;
  Size: LongWord);
var
  I: Integer;
begin
  if Hi - Lo <> Size then
    raise EMachineError.CreateFmt(
      'attach_memory: range %x..%x is %d bytes but buffer is %d',
      [Lo, Hi, Hi - Lo, Size]);
  SetLength(Regions, Length(Regions) + 1);
  Regions[High(Regions)].Lo := Lo;
  Regions[High(Regions)].Hi := Hi;
  Regions[High(Regions)].Buf := Buf;
  for I := (Lo and $7FFFFF) shr 12 to ((Hi - 1) and $7FFFFF) shr 12 do
    PageMap[I] := High(Regions);
end;

function TCore.DefIoReadB(Mode, Port: LongWord): Byte;
begin
  Result := 0;
end;

function TCore.DefIoReadW(Mode, Port: LongWord): Word;
begin
  Result := 0;
end;

procedure TCore.DefIoWriteB(Mode, Port: LongWord; V: Byte);
begin
end;

procedure TCore.DefIoWriteW(Mode, Port: LongWord; V: Word);
begin
end;

function TCore.IoReadB(Mode, Port: LongWord): Byte;
begin
  Result := FIoReadB(Mode, Port);
end;

function TCore.IoReadW(Mode, Port: LongWord): Word;
begin
  Result := FIoReadW(Mode, Port);
end;

procedure TCore.IoWriteB(Mode, Port: LongWord; V: Byte);
begin
  FIoWriteB(Mode, Port, V);
end;

procedure TCore.IoWriteW(Mode, Port: LongWord; V: Word);
begin
  FIoWriteW(Mode, Port, V);
end;

end.

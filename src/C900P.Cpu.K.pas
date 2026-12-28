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
  { 8 MB: 128 segments of 64 KB, all the Z8001 can address (23 bits). }
  MEM_SIZE      = 8 * 1024 * 1024;
  { The boot EPROM pair fills the first 32 KB of segment 0. }
  ROM_WINDOW    = $8000;
  { What a read of an address with nothing behind it returns: the data bus
    floats high. }
  OPEN_BUS_MEM  = $FF;
  { RAM starts at segment 8 (physical 080000 hex); below it are the ROM and
    device windows. }
  FIRST_RAM_SEG = 8;
  { The C900 runs its Z8001 at 6 MHz. }
  CPU_CLOCK_HZ  = 6000000;

  { data-access translation memo: direct-mapped by logical 256-byte
    line, valid while the MMU revision epoch matches (the fetch memo is
    the single-entry sequential special case) }
  DATA_MEMO_SIZE = 1 shl 12;

  { FCW flag bits [C: c900/cpu/z8001_k.py] }
  { FCW is the Z8001's Flag and Control Word. The low byte holds the
    arithmetic flags, the high byte the processor mode. }
  F_C   = $0080;  { carry }
  F_Z   = $0040;  { zero }
  F_S   = $0020;  { sign: the top bit of the result }
  F_PV  = $0010;  { parity (byte logic) or signed overflow (arithmetic) }
  F_DA  = $0008;  { decimal adjust: 1 after a subtract, for DAB }
  F_H   = $0004;  { half carry, out of bit 3, for DAB }
  F_SEG = $8000;  { 1 = segmented addressing, 0 = 16-bit addresses }
  F_SN  = $4000;  { 1 = system mode, 0 = normal (user) mode }
  F_EPU = $2000;  { 1 = an extended processing unit is present }
  F_VIE = $1000;  { vectored interrupts enabled }
  F_NVIE = $0800;  { non-vectored interrupts enabled }

  { The four flags that condition codes test and that SETFLG/RESFLG/COMFLG
    can name. }
  FLAG_MASK4 = F_C or F_Z or F_S or F_PV;

  { Reasons for a trap, as held in TCore.TrapReq (0 means none pending).
    These numbers are private to the emulator; the hardware identifies a
    trap only by which PSA entry it uses. }
  TRAP_RESERVED    = 1;  { opcode with no defined meaning }
  TRAP_PRIVILEGED  = 2;  { privileged instruction in normal mode }
  TRAP_SYSCALL     = 3;  { SC instruction }
  TRAP_BREAKPOINT  = 4;  { BPT instruction }
  TRAP_EPU         = 5;  { EPU opcode with no EPU fitted }
  TRAP_SEGMENT     = 6;  { memory access refused by the MMU }
  TRAP_VI          = 7;  { vectored interrupt; only seen in LastTrap }

  { PSA vector-table offsets (Z8001, 8-byte entries) [S: MAME z8000cpu.h
    + the C900 boot ROM's own PSA at 0x0000-0x0037] }
  { PSA is the Program Status Area, the Z8001's vector table. Each 8-byte
    entry is a reserved word, the new FCW, then the new PC as segment and
    offset. }
  PSA_RST     = $00;  { reset }
  PSA_EPU     = $08;  { extended instruction (EPU) trap }
  PSA_TRAP    = $10;  { reserved and privileged instruction trap }
  PSA_SYSCALL = $18;  { system call }
  PSA_SEGTRAP = $20;  { segment trap }
  PSA_NMI     = $28;  { non-maskable interrupt }
  PSA_NVI     = $30;  { non-vectored interrupt }
  PSA_VI      = $38;  { vectored interrupt: the FCW they all share }
  VI_PERVEC   = $3C;  { table of PCs, one per vector number }

type
  { Raised when guest code or a caller does something the emulator does not
    model. Stopping loudly is deliberate: a guessed value would hide the
    fault. }
  EMachineError = class(Exception);

  { The whole of physical memory. TByteArray is also used, through
    PByteArray, as the type of smaller device buffers, so indexing one past
    its real size is not caught by the compiler. }
  TByteArray = array[0..MEM_SIZE - 1] of Byte;
  PByteArray = ^TByteArray;

  { The board's address translation callback. It takes a logical address
    and returns the physical one. Suppress comes back True when the MMU
    refuses the access, in which case no memory cycle may happen. }
  TMemXlateHook = function(Addr: LongWord; IsFetch, IsWrite: Boolean;
                           var Suppress: Boolean): LongWord of object;

  { I/O callbacks. Mode is 0 for standard I/O (IN, OUT) and 1 for Special
    I/O (SIN, SOUT), which is how the CPU reaches the MMU. }
  TIoReadB = function(Mode, Port: LongWord): Byte of object;
  TIoReadW = function(Mode, Port: LongWord): Word of object;
  TIoWriteB = procedure(Mode, Port: LongWord; V: Byte) of object;
  TIoWriteW = procedure(Mode, Port: LongWord; V: Word) of object;

  { A device buffer, such as video RAM, mapped at physical Lo up to but not
    including Hi. }
  TMemRegion = record
    Lo, Hi: LongWord;
    Buf: PByteArray;
  end;

  { One line of the data translation memo.
    Epoch  the MMU revision this mapping was taken at
    Hi     the logical address divided by 256 (the tag)
    Phys   the physical address the MMU gave }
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
    Data: PByteArray;  { the flat 8 MB, shared with TCore.Mem }
    RomSize: LongWord;  { bytes of read-only ROM at address 0 }
    RamSegLo: Integer;  { first segment with RAM in it }
    RamSegHi: Integer;  { last segment with RAM; below RamSegLo = none }
    Regions: array of TMemRegion;  { device buffers, in attach order }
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

  { What follows the opcode word in the instruction stream: nothing, an
    immediate byte, word or long, or an address. }
  TTrailKind = (trNone, trImm8, trImm16, trImm32, trAddr);

  { A TFormRec describes one operand layout. Its name spells out the
    opcode's four hex digits, for example "Z01_ssN0_dddd": Z01 is the fixed
    first byte, ssN0 a source register field that may not be 0, and dddd
    the destination register. "Pos" fields count those digits from the
    left; 0 to 3 are in the opcode word, 4 to 7 in a second instruction
    word if there is one. The table itself is generated into opmap.inc. }
  { Precomputed MAME handler-name form (ports z8001_k.Form) }
  TFormRec = record
    Handler: string[56];  { the layout's name, as described above }
    HasD: Boolean; DPos: Byte; DIsN: Boolean;  { destination field: present, where, non-zero }
    HasS: Boolean; SPos: Byte; SIsN: Boolean;  { source field: present, where, non-zero }
    CPos: Byte; HasC: Boolean;  { condition code or count field }
    Trail: array[0..2] of TTrailKind;  { the words after the opcode, in order }
    TrailCount: Byte;
    MaxNib: Byte;  { highest digit position that is used }
    HasXxxx: Boolean;  { base-index form: xxxx is an index register in the second word }
    HasImmTok: Boolean;  { the name contains an immediate }
  end;

{ opmap.inc is generated by tools/gen_opmap. It defines TMnem (one value
  per instruction family), OpMnem (opcode word to family), OpFormIdx
  (opcode word to layout) and Forms (the layouts). }
{$i opmap.inc}

type
  { The complete state of one Z8001, with the primitive operations that the
    instruction handlers in C900P.Cpu.Ops are built from. }
  TCore = class(TObject)
  public
    Mem: PByteArray;  { physical memory, 8 MB, owned by this object }
    Regs: array[0..15] of Word;  { R0..R15; R14/R15 is the current stack pointer }
    Fcw: Word;  { flag and control word }
    Pc: LongWord;  { program counter: segment in bits 16-22, offset below }
    PcB15: Byte;  { bit 15 of the PC's segment word, kept so a pushed PC reads back unchanged }
    AddrB15: Byte;  { the same bit, from the last address operand }
    Refresh: Word;  { refresh control register (LDCTL); no effect here }
    PsapSeg: Word;  { PSAP: segment of the vector table }
    PsapOff: Word;  { PSAP: offset of the vector table }
    NspSeg: Word;  { the other mode's R14; see ChangeFcw }
    NspOff: Word;  { the other mode's R15; see ChangeFcw }
    Halt: Boolean;  { stopped by HALT, waiting for an interrupt }
    Trace: Boolean;
    TrapReq: Integer;  { TRAP_* waiting for the next step, or 0 }
    TrapTag: Word;  { segment trap: the word the MMU supplied }
    TrapOpWord: Word;  { other traps: the opcode that caused it }
    ViLine: Boolean;  { interrupt request line, refreshed every step }
    ViVector: Byte;  { vector the requesting device supplies }
    ViTaken: Boolean;  { the step just run took the interrupt }
    Mo: Boolean;  { MO (multi-micro out) line, set by MSET/MRES }
    Mi: Boolean;  { MI (multi-micro in) line, read by MBIT }
    LastTrap: Integer;  { last trap delivered, for tests and diagnostics }
    MemXlate: TMemXlateHook;  { address translation, or nil for none }
    XlateEpoch: ^LongWord;  { points at the MMU's revision counter }
    { One-entry memo for instruction fetches: the MMU revision, the logical
      address divided by 256, and the physical address found for it. }
    FcEpoch: LongWord;
    FcHi: LongWord;
    FcPhys: LongWord;
    DataMemo: array[0..DATA_MEMO_SIZE - 1] of TDataMemoEntry;
    { translation memos (fetch + data) skip the MMU's A_REF/A_CHG latching
      on hits. Default False = strict-oracle behaviour: every access
      latches through TZ8010.Translate (fidelity first). Set True (or env
      C900P_FAST_XLATE=1) for the memoised fast path. }
    MemoXlate: Boolean;
    Phys: TPhysicalMemory;  { presence-aware memory, or nil to use Mem raw }
    { I/O callbacks. They start as the Def* stubs below and the board
      replaces them. }
    FIoReadB: TIoReadB;
    FIoReadW: TIoReadW;
    FIoWriteB: TIoWriteB;
    FIoWriteW: TIoWriteW;
    StepCount: LongWord;  { steps run since power-on }

    constructor Create;
    destructor Destroy; override;

    { Register access. Register numbers are masked rather than checked, as
      the hardware does. RHn/RLn are the byte halves, RRn a pair, RQn a
      group of four. }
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
    { Memory access. Addr is always a packed logical address: segment in
      bits 16-22, offset in bits 0-15. This differs from the form held in
      registers, where the segment sits in bits 24-30. }
    function Adj(Addr: LongWord): LongWord inline;
    function Xlate(Addr: LongWord; IsFetch, IsWrite: Boolean;
                   out Suppress: Boolean): LongWord;
    function RdB(Addr: LongWord): Byte inline;
    function RdW(Addr: LongWord): Word inline;
    function RdL(Addr: LongWord): LongWord;
    procedure WrB(Addr: LongWord; V: Byte) inline;
    procedure WrW(Addr: LongWord; V: Word) inline;
    procedure WrL(Addr: LongWord; V: LongWord);
    { Pointer arithmetic that wraps inside the 64 KB segment and never
      carries into the segment number. }
    class function AddrAdd(Addr, D: LongWord): LongWord; static inline;
    class function AddrSub(Addr, D: LongWord): LongWord; static inline;
    { Convert between packed addresses and address registers: a register
      pair in segmented mode, one register otherwise. }
    function AddrFromReg(Reg: Integer): LongWord inline;
    procedure AddrToReg(Reg: Integer; Addr: LongWord);
    procedure AddToAddrReg(Reg: Integer; D: LongWord) inline;
    procedure SubFromAddrReg(Reg: Integer; D: LongWord) inline;
    { The stack pointer's register number for the current mode. }
    function SpReg: Integer inline;

    { Instruction stream and program counter. }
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

    { Arithmetic kernels, shared by all operand sizes. Each computes a
      result and sets the FCW flags. Mask selects the operand width, Bits
      is that width in bits, and ByteOp enables the DA and H flags, which
      only byte operations touch. }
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

    { Pushes and pops on the current mode's stack. }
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

{ True if V has an even number of 1 bits. The upper four bits are folded
  onto the lower four, which keeps the parity, and the result is looked up
  in a 16-bit constant. }
function ParityEven(V: Byte): Boolean; inline;
begin
  { bit n of $6996 = parity of the 4-bit number n }
  Result := (($6996 shr ((V xor (V shr 4)) and 15)) and 1) = 0;
end;

{ Power-on state: memory cleared, segmented system mode, no board attached.
  The board fills in MemXlate, Phys and the I/O callbacks afterwards. }
constructor TCore.Create;
var
  I: Integer;
begin
  inherited Create;
  New(Mem);
  FillChar(Mem^, MEM_SIZE, 0);
  Fcw := F_SEG or F_SN;
  Pc := 0;
  { MI always reads as 1; nothing in the emulator drives it. }
  Mi := True;
  MemXlate := nil;
  XlateEpoch := nil;
  FcEpoch := 0;
  { No address has this tag, so the first fetch always misses the memo. }
  FcHi := $FFFFFFFF;
  FcPhys := 0;
  MemoXlate := GetEnvironmentVariable('C900P_FAST_XLATE') = '1';
  FillChar(DataMemo, SizeOf(DataMemo), 0);
  DataMemo[0].Hi := $FFFFFFFF; { any single entry suffices to poison; do all }
  for I := 0 to DATA_MEMO_SIZE - 1 do
    { The same impossible tag marks every data memo line as empty. }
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

{ Byte registers 0 to 7 are RH0..RH7, the high halves of R0..R7. 8 to 15
  are RL0..RL7, the low halves of the same registers. }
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

{ Store one byte register, leaving the other half of its word alone. }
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

{ A register pair: the even register holds the high word. An odd N is
  rounded down. }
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

{ A register quad, highest word first. Used by the 32-bit multiply and
  divide. }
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

{ Segmented mode decides how addresses, the PC and the stack are handled
  throughout. }
function TCore.SegMode: Boolean;
begin
  Result := (Fcw and F_SEG) <> 0;
end;

function TCore.SysMode: Boolean;
begin
  Result := (Fcw and F_SN) <> 0;
end;

{ Limit an address to 23 bits. In non-segmented mode an address has no
  segment of its own, so it takes the PC's segment. }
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

{ Translate a logical address to a physical one, through the memos when
  they are enabled and the MMU otherwise. }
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
  { Data memo lookup. The table is direct-mapped: the low 12 bits of the
    line number pick the slot, and the full number is compared. }
  if (not IsFetch) and MemoXlate and (XlateEpoch <> nil) then
    if (DataMemo[(Addr shr 8) and (DATA_MEMO_SIZE - 1)].Epoch = XlateEpoch^) and
       (DataMemo[(Addr shr 8) and (DATA_MEMO_SIZE - 1)].Hi = (Addr shr 8)) then
    begin
      Suppress := False;
      Result := (DataMemo[(Addr shr 8) and (DATA_MEMO_SIZE - 1)].Phys and
                 $FFFF00) or (Addr and $FF);
      Exit;
    end;
  { No memo hit. Without a board attached, logical and physical addresses
    are the same. }
  if MemXlate = nil then
  begin
    Suppress := False;
    Result := Addr;
  end
  else
    Result := MemXlate(Addr, IsFetch, IsWrite, Suppress);
  { Remember a successful fetch translation. A refused one is never
    remembered, because the MMU has to see and record every violation. }
  if IsFetch and (not IsWrite) and (not Suppress) and MemoXlate and
     (XlateEpoch <> nil) then
  begin
    FcEpoch := XlateEpoch^;
    FcHi := Addr shr 8;
    FcPhys := Result;
  end;
  { Remember a successful data translation. Reads and writes share the
    entry, so with the memo enabled a write to a page last read is not
    checked again for write permission. }
  if (not IsFetch) and (not Suppress) and MemoXlate and (XlateEpoch <> nil) then
  begin
    E := @DataMemo[(Addr shr 8) and (DATA_MEMO_SIZE - 1)];
    E^.Epoch := XlateEpoch^;
    E^.Hi := Addr shr 8;
    E^.Phys := Result;
  end;
  { note: {$B+} is on, so nil-checks must be nested, not chained }
end;

{ Data reads and writes. A cycle the MMU refuses reads as 0 or writes
  nothing; the segment trap follows later, once the board sees the MMU's
  request. }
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
  { The Z8001 ignores bit 0 of a word address, so words are always
    even-aligned. }
  A := A and $7FFFFE;
  if Sup then
    Result := 0
  else if Phys <> nil then
    Result := Phys.ReadW(A)
  else
    Result := (Word(Mem^[A]) shl 8) or Mem^[A + 1];
end;

{ Longs are two word cycles, high word at the lower address. }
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

{ Only the 16-bit offset moves; the segment stays put. }
class function TCore.AddrAdd(Addr, D: LongWord): LongWord;
begin
  Result := (Addr and $FFFF0000) or ((Addr + D) and $FFFF);
end;

class function TCore.AddrSub(Addr, D: LongWord): LongWord;
begin
  Result := (Addr and $FFFF0000) or ((Addr - D) and $FFFF);
end;

{ In segmented mode the register pair holds the segment in bits 24-30 of
  the long. Bring it down to bits 16-22, the packed form. }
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

{ The reverse: spread a packed address across a register pair, with bit 15
  of the segment word clear. }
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

{ Step an address register, as autoincrement instructions do. In a pair
  only the odd register, the offset, changes. }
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

{ Move the PC past N bytes of code. In segmented mode it wraps within its
  segment. }
procedure TCore.Advance(N: LongWord);
begin
  if SegMode then
    Pc := (Pc and $FFFF0000) or ((Pc + N) and $FFFF)
  else
    Pc := (Pc + N) and $7FFFFF;
end;

{ Fetch the next word of the instruction stream and step the PC over it. }
function TCore.FetchW: Word;
var
  A: LongWord;
  Sup: Boolean;
begin
  { fetch-memo hit inlined (the memo in Xlate covers 62%+ of fetches;
    inlining skips the Xlate call frame on those) }
  { The memo is only ever filled when MemoXlate is on. When it is off, FcHi
    keeps its impossible value and this test always fails. }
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
  { A refused fetch supplies 0; the segment trap is what the guest notices. }
  if Sup then
    Result := 0
  else if Phys <> nil then
    Result := Phys.ReadW(A)
  else
    Result := (Word(Mem^[A]) shl 8) or Mem^[A + 1];
  Advance(2);
end;

{ Fetch an address operand. Segmented addresses come in two sizes. With bit
  15 of the first word set, a full 16-bit offset follows in a second word.
  With it clear, the word itself carries an 8-bit offset and the operand is
  one word long. }
function TCore.FetchAddr: LongWord;
var
  Seg: Word;
begin
  Seg := FetchW;
  if SegMode then
  begin
    { Keep bit 15 for SetPcAddr, in case this address is a jump target. }
    AddrB15 := (Seg shr 15) and 1;
    if (Seg and $8000) <> 0 then
      Result := ((Seg and $7F00) shl 8) or FetchW
    else
      Result := ((Seg and $7F00) shl 8) or (Seg and $FF);
  end
  else
    Result := Seg;
end;

{ Set the PC from a packed address. Non-segmented code stays in its current
  segment. }
procedure TCore.SetPc(Addr: LongWord);
begin
  if SegMode then
    Pc := Addr and $7FFFFF
  else
    Pc := (Pc and $FFFF0000) or (Addr and $FFFF);
end;

{ Set the PC from the register or stack form of a segmented address,
  segment in bits 24-30. }
procedure TCore.SetPcLong(SegAddr: LongWord);
begin
  PcB15 := (SegAddr shr 31) and 1;
  Pc := (((SegAddr and $7F000000) shr 8) or (SegAddr and $FFFF)) and $7FFFFF;
end;

{ Jump through an address register. }
procedure TCore.SetPcReg(Reg: Integer);
begin
  if SegMode then
    SetPcLong(Rl(Reg))
  else
    SetPc(Rw(Reg));
end;

{ Jump to the address FetchAddr last returned. }
procedure TCore.SetPcAddr(Addr: LongWord);
begin
  if SegMode then
    PcB15 := AddrB15;
  SetPc(Addr);
end;

{ The form of the PC that goes on the stack, including the preserved bit
  15. }
function TCore.MakeSegPc(Addr: LongWord): LongWord;
begin
  Result := ((Addr and $7F0000) shl 8) or
            (LongWord($80000000) * PcB15) or (Addr and $FFFF);
end;

{ Evaluate a condition code, the 4-bit field of JP, JR, RET, TCC and
  others. Codes 8 to 15 are the opposites of 0 to 7. "V <> S" is the usual
  signed comparison: the sign flag is wrong exactly when overflow occurred. }
function TCore.Cc(N: Integer): Boolean;
var
  C, Z, S, V: Boolean;
begin
  C := (Fcw and F_C) <> 0;
  Z := (Fcw and F_Z) <> 0;
  S := (Fcw and F_S) <> 0;
  V := (Fcw and F_PV) <> 0;
  case N and 15 of
    0: Result := False;  { F: never }
    1: Result := V <> S;  { LT: signed less than }
    2: Result := Z or (V <> S);  { LE: signed less than or equal }
    3: Result := Z or C;  { ULE: unsigned less than or equal }
    4: Result := V;  { OV or PE: overflow, or even parity }
    5: Result := S;  { MI: minus }
    6: Result := Z;  { Z or EQ }
    7: Result := C;  { C or ULT: unsigned less than }
    8: Result := True;  { always }
    9: Result := V = S;  { GE: signed greater than or equal }
    10: Result := (not Z) and (V = S);  { GT: signed greater than }
    11: Result := (not Z) and (not C);  { UGT: unsigned greater than }
    12: Result := not V;  { NOV or PO: no overflow, or odd parity }
    13: Result := not S;  { PL: plus }
    14: Result := not Z;  { NZ or NE }
    else Result := not C;  { NC or UGE: unsigned greater than or equal }
  end;
end;

{ Trim Res to the operand width and set Z or S from it. This only ever sets
  flags, so the caller clears the old ones first. }
procedure TCore.Zs(var Res: LongWord; Bits: Integer; Mask: LongWord);
begin
  Res := Res and Mask;
  if Res = 0 then
    Fcw := Fcw or F_Z
  else if (Res and (LongWord(1) shl (Bits - 1))) <> 0 then
    Fcw := Fcw or F_S;
end;

{ As Zs for a byte, and also set the parity flag. }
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

{ D + V + Cin, setting every flag. The sum is made in 64 bits so that a
  carry out of a 32-bit add can be seen. }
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
  { A sum that does not fit the operand width carried out of it. }
  if R > QWord(Mask) then
    Fcw := Fcw or F_C;
  { Signed overflow: both operands had the same sign and the result has the
    other one. }
  if ((not (D xor V)) and (D xor Res) and (LongWord(1) shl (Bits - 1))) <> 0 then
    Fcw := Fcw or F_PV;
  if ByteOp then
  begin
    { H is the carry out of bit 3. It shows as the low digit getting
      smaller. With a carry in, the low digit can also come back to the
      same value, which is the second test. }
    Fcw := Fcw and not F_DA;
    if ((Res and 15) < (D and 15)) or
       (((Res and 15) = (D and 15)) and ((V and 15) <> 0) and (Cin <> 0)) then
      Fcw := Fcw or F_H;
  end;
  Result := Res;
end;

{ D - V - Cin, setting every flag. The Z8001's carry flag means "borrow"
  after a subtraction. Compare uses this too and throws the result away. }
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
  { A negative difference means a borrow was needed. }
  if R < 0 then
    Fcw := Fcw or F_C;
  { Signed overflow: the operands had different signs and the result's sign
    is not D's. }
  if ((D xor V) and (D xor Res) and (LongWord(1) shl (Bits - 1))) <> 0 then
    Fcw := Fcw or F_PV;
  if ByteOp then
  begin
    { Tells a following DAB that it is correcting a subtraction. H is the
      borrow into bit 3. }
    Fcw := Fcw or F_DA;
    if ((Res and 15) > (D and 15)) or
       (((Res and 15) = (D and 15)) and ((V and 15) <> 0) and (Cin <> 0)) then
      Fcw := Fcw or F_H;
  end;
  Result := Res;
end;

{ Flags for AND, OR, XOR and COM. C is left alone. P/V becomes parity for
  bytes but is left alone for words, as on the real chip. }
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

{ INC: like an add, except that the carry flag is not touched. }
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

{ DEC: like a subtract, except that the carry flag is not touched. }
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

{ NEG: subtract from 0. }
function TCore.KNeg(D, Mask: LongWord; Bits: Integer): LongWord;
var
  Res: LongWord;
begin
  Res := (LongWord(0) - D) and Mask;
  Fcw := Fcw and not (F_C or F_Z or F_S or F_PV);
  Zs(Res, Bits, Mask);
  { Negating anything but 0 borrows. }
  if Res <> 0 then
    Fcw := Fcw or F_C;
  { The most negative number has no positive counterpart, so it overflows
    and stays as it was. }
  if Res = (Mask shr 1) + 1 then
    Fcw := Fcw or F_PV;
  Result := Res;
end;

{ TEST: set Z and S from an operand, plus parity for bytes. }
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

{ Push one word: move the stack pointer down 2, then store. The extra "and
  1" term first rounds an odd stack pointer down, as word accesses do. }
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

{ Pop one word: read, then move the stack pointer up 2, again rounding an
  odd one. }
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

{ The low word goes first, so the long ends up high word first in memory. }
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

{ The return address: two words in segmented mode, one otherwise. }
procedure TCore.PushPC;
begin
  if SegMode then
    PushL(MakeSegPc(Pc))
  else
    PushW(Pc);
end;

{ Load the FCW and switch stack pointers if the mode changes. Normal and
  system mode each have their own R14 and R15. The registers hold the
  current mode's pair, and NspSeg/NspOff hold the other one, so changing
  mode swaps them. }
procedure TCore.ChangeFcw(NewFcw: Word);
var
  T: Word;
begin
  NewFcw := NewFcw and $FFFF;
  { R15 is separate in the two modes, so any change between them swaps it. }
  if ((NewFcw xor Fcw) and F_SN) <> 0 then
  begin
    T := Rw(15);
    SetRw(15, NspOff);
    NspOff := T;
  end;
  { R14 is part of the stack pointer only in segmented mode. The two
    branches below reproduce when the reference model swaps it: entering
    system mode, or changing segmentation within system mode, and leaving
    segmented system mode for normal mode. }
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

{ Packed address of the vector table. Only the segment number of PSAP's
  first word counts. }
function TCore.PsaBase: LongWord;
begin
  Result := ((PsapSeg and $7F00) shl 8) or (PsapOff and $FFFF);
end;

{ Read the new PC out of a PSA entry: the segment is at +4, the offset at
  +6. }
function TCore.PsaPC(Entry: LongWord): LongWord;
var
  PcSeg, PcOff: Word;
begin
  PcSeg := RdW(AddrAdd(Entry, 4));
  PcOff := RdW(AddrAdd(Entry, 6));
  Result := (((PcSeg and $7F00) shl 8) or (PcOff and $FFFF)) and $7FFFFF;
end;

{ Take the pending trap. The order matters: switch to segmented system mode
  first so that the state goes on the system stack, push PC, FCW and the
  identifier word, then load the new FCW and PC from the PSA. }
procedure TCore.DeliverTrap;
var
  Vec: LongWord;
  Third: Word;
  OldFcw: Word;
  Entry: LongWord;
  NewFcw: Word;
  NewPc: LongWord;
begin
  { Which table entry this trap uses. Three kinds share one entry and the
    handler tells them apart by the opcode. }
  case TrapReq of
    TRAP_RESERVED, TRAP_PRIVILEGED, TRAP_BREAKPOINT: Vec := PSA_TRAP;
    TRAP_SYSCALL: Vec := PSA_SYSCALL;
    TRAP_EPU: Vec := PSA_EPU;
    TRAP_SEGMENT: Vec := PSA_SEGTRAP;
  else
    raise EMachineError.Create('DeliverTrap: bad trap_req ' + IntToStr(TrapReq));
  end;
  { The third word pushed lets the handler find out what happened. }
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
  { The entry is read after the switch, so these are system-mode accesses. }
  NewFcw := RdW(AddrAdd(Entry, 2));
  NewPc := PsaPC(Entry);
  ChangeFcw(NewFcw);
  Pc := NewPc;
  PcB15 := 0;
  LastTrap := TrapReq;
  { The request has been dealt with; allow another. }
  TrapReq := 0;
  TrapTag := 0;
  TrapOpWord := 0;
end;

{ Called by the board when the MMU wants a segment trap. A trap that is
  already waiting is not replaced. }
procedure TCore.RequestSegmentTrap(AckWord: Word);
begin
  if TrapReq = 0 then
  begin
    TrapReq := TRAP_SEGMENT;
    TrapTag := AckWord and $FFFF;
  end;
end;

{ A device asks for a vectored interrupt. The board calls this afresh
  before each step, because the request line is level-sensitive. }
procedure TCore.RequestVI(Vector: Byte);
begin
  ViLine := True;
  ViVector := Vector and $FF;
end;

{ Take the vectored interrupt. This is like DeliverTrap, but all vectors
  share one FCW, and each vector number then selects its own PC from the
  table that follows. }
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
  { Vector 0 uses the first PC, which lies within the entry itself. }
  if Vec = 0 then
    NewPc := PsaPC(Entry)
  else
  begin
    { Each PC takes 4 bytes but is reached by twice the vector, so usable
      vector numbers are even. }
    Slot := (Base + VI_PERVEC + 2 * Vec) and $7FFFFF;
    PcSeg := RdW(Slot);
    PcOff := RdW(AddrAdd(Slot, 2));
    NewPc := (((PcSeg and $7F00) shl 8) or (PcOff and $FFFF)) and $7FFFFF;
  end;
  ChangeFcw(NewFcw);
  Pc := NewPc;
  PcB15 := 0;
  LastTrap := TRAP_VI;
  { Tells the board that the request was accepted, so it can clear the disk
    controller's. }
  ViTaken := True;
  ViLine := False;
end;

{ Guard for privileged instructions. Returns True, with the trap requested,
  if the CPU is in normal mode; the handler must then return without doing
  anything. }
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

{ Reset sequence: the first FCW is read from address 2 and the first PC
  from 4 and 6, which are in the ROM. }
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

{ Until the board sets them, there is no ROM and no RAM (the high segment
  is below the low one). }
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

{ The device region holding this address, or -1. One table lookup, by 4 KB
  page. }
function TPhysicalMemory.RegionAt(A: LongWord): Integer;
begin
  Result := PageMap[(A and $7FFFFF) shr 12];
end;

{ True if RAM or a device answers at this address. The ROM is not counted. }
function TPhysicalMemory.Populated(A: LongWord): Boolean;
var
  Seg: LongWord;
begin
  Seg := A shr 16;
  if RegionAt(A) >= 0 then
    Exit(True);
  Result := (RamSegLo <= Integer(Seg)) and (Integer(Seg) <= RamSegHi);
end;

{ A physical read. The order of the tests is the priority: ROM, then device
  regions, then RAM, then open bus. }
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

{ As ReadB, for an even-aligned big-endian word. }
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

{ A physical write. Writes to ROM and to empty addresses vanish, as on the
  real bus. }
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

{ Map a device buffer. Hi is one past the end, and the range must match the
  buffer exactly. }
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
  { Point each page the region touches at it. Pages are the finest unit, so
    two regions must not share one. }
  for I := (Lo and $7FFFFF) shr 12 to ((Hi - 1) and $7FFFFF) shr 12 do
    PageMap[I] := High(Regions);
end;

{ With no board attached, I/O reads 0 and writes are dropped. }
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

{ Entry points used by the instruction handlers; they forward to whichever
  callbacks are installed. }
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

{$mode objfpc}{$H+}{$B+}
unit C900P.Mmu;

{ Z8010 MMU model + Special I/O bank (spec 01 sections 5.3, 6; ports
  c900/mmu/z8010.py and c900/mmu/sio.py). Semantics per the Zilog Z8010
  MMU Product Specification (datasheet is the arbiter; MAME does not
  model this device). Undefined MMU usage raises EMachineError.
}

interface

uses
  C900P.Cpu.K, C900P.Bus;

const
  { Attribute bits of a segment descriptor. }
  A_REF  = $80;  { REF: the segment has been accessed }
  A_CHG  = $40;  { CHG: the segment has been written to }
  A_DIRW = $20;  { DIRW: grows downwards, as a stack; the limit is a lower bound }
  A_DMAI = $10;  { DMAI: no DMA access }
  A_EXC  = $08;  { EXC: execute only }
  A_CPUI = $04;  { CPUI: no CPU access }
  A_SYS  = $02;  { SYS: system mode only }
  A_RD   = $01;  { RD: read only }

  { Bits of the mode register. }
  M_MSEN = $80;  { MSEN: master enable }
  M_TRNS = $40;  { TRNS: translate; 0 passes addresses through }
  M_URS  = $20;  { URS: this chip handles segments 64-127 instead of 0-63 }
  M_MST  = $10;  { MST: respond only in the CPU mode that NMS names }
  M_NMS  = $08;  { NMS: 1 = normal mode, 0 = system mode }
  M_ID   = $07;  { the chip's ID number }

  { Bits of the violation type register, which tells the trap handler what
    went wrong. }
  V_FAIL  = $80;  { a further violation came before the first was cleared }
  V_SWW   = $40;  { secondary write warning }
  V_PWW   = $20;  { primary write warning: a stack is close to its limit }
  V_EXCV  = $10;  { data access to an execute-only segment }
  V_CPUIV = $08;  { CPU access to a segment closed to it }
  V_SLV   = $04;  { outside the segment's limit }
  V_SYSV  = $02;  { normal-mode access to a system segment }
  V_RDV   = $01;  { write to a read-only segment }

  V_ALL = V_RDV or V_SYSV or V_CPUIV or V_EXCV or V_SLV or V_PWW or
          V_SWW or V_FAIL;

type
  { Raised for commands the Z8010 does not define. }
  EMmuCommandError = class(EMachineError);

  { One of the 64 segment descriptors. Base is the physical start and Limit
    the size, both in units of 256 bytes. Limit holds the number of blocks
    less one, or for a DIRW segment the lowest valid block. }
  TDesc = record
    Base: Word;
    Limit: Byte;
    Attr: Byte;
  end;

  { The Z8010's registers and its translation logic. The CPU sets it up
    through the SIO bank below; the board calls Translate for each memory
    access. }
  TZ8010 = class(TObject)
  public
    Desc: array[0..63] of TDesc;  { the segment table }
    Mode: Byte;  { mode register }
    Sar: Byte;  { segment address register: the descriptor that commands act on }
    Dsc: Byte;  { descriptor selection counter: the byte of it, 0-3 }
    Vtr: Byte;  { violation type }
    VSeg: Byte;  { segment of the violating access }
    VOffHi: Byte;  { high byte of its offset }
    ISeg: Byte;  { segment of the instruction that made it }
    IOffHi: Byte;  { high byte of that instruction's offset }
    InstrSeg: Byte;  { where the current instruction is, before any violation }
    InstrOffHi: Byte;  { see NoteInstruction }
    BusStatus: Byte;  { bus status at the time of the violation }
    SegmentTrap: Boolean;  { asking the CPU for a segment trap }
    { bumped on every register/descriptor write; invalidates the
      per-segment translation cache below }
    Rev: LongWord;
    constructor Create;
    procedure Reset;
    { Turn a logical address into a physical one and check that the access
      is allowed. NsNormal is True in normal mode. VtrFlags returns any
      violation, and Suppress is True if the access must not happen. }
    function Translate(Seg, Off: LongWord; NsNormal, IsWrite,
      IsFetchOrRel, IsDma: Boolean; Status: Byte;
      out VtrFlags: Byte; out Suppress: Boolean): LongWord;
    { Record the address of the instruction fetch in progress. }
    procedure NoteInstruction(Seg, Off: LongWord);
  private
    { per-(segment, NsNormal) translation cache (hot path: the CPU
      re-accesses the same segments constantly); an entry is valid while
      its CRev matches Rev and it was not invalidated by a rare
      violation/warning path }
    CRev: array[0..63, 0..1] of LongWord;  { the Rev this entry was made at }
    CActive: array[0..63, 0..1] of Boolean;  { the MMU responds to the segment at all }
    CTrns: array[0..63, 0..1] of Boolean;  { translation is switched on }
    CBase: array[0..63, 0..1] of Word;  { copies of the descriptor's fields }
    CLimit: array[0..63, 0..1] of Byte;
    CAttr: array[0..63, 0..1] of Byte;
    function TranslateActive(Seg: LongWord; NsNormal: Boolean): Boolean;
    function Legal(Attr: Byte; Limit: Byte; Off: LongWord): Boolean;
    function Phys(Base: Word; Off: LongWord): LongWord;
    procedure Latch(Seg, Off: LongWord; Flags: Byte; NsNormal, IsWrite: Boolean;
      Status: Byte);
    function LatchViolation(Seg, Off: LongWord; Flags: Byte; NsNormal,
      IsWrite: Boolean; Status: Byte): Byte;
    function LatchWarning(Seg, Off: LongWord; NsNormal, IsWrite: Boolean;
      Status: Byte): Byte;
  end;

{ The Z8010's command set. The command number is the high byte of the
  Special I/O port. }
procedure MmuAdvance(Z: TZ8010; Cmd: Byte);
function MmuCmdRead(Z: TZ8010; Cmd: Byte): Byte;
procedure MmuCmdWrite(Z: TZ8010; Cmd: Byte; Val: Byte);

type
  { Special I/O window routing (cmd<<8)|low to attached Z8010s. }
  TZ8010SioBank = class(TBusDevice)
  public
    ByLow: array[0..255] of TZ8010;  { the MMU at each low port byte, or nil }
    Names: array[0..255] of string[24];  { its name, for error messages }
    constructor Create;
    procedure AttachMmu(Mmu: TZ8010; PortLow: Byte; const Name: string);
    function RangeLo: LongWord; override;
    function RangeHi: LongWord; override;
    function Read(Mode, Addr: LongWord): Byte; override;
    procedure Write(Mode, Addr: LongWord; Value: Byte); override;
    function ReadW(Mode, Addr: LongWord): Word; override;
    procedure WriteW(Mode, Addr: LongWord; Value: Word); override;
  private
    function Decode(Mode, Addr: LongWord; out Mmu: TZ8010;
      out Name: string; out Cmd: Byte): Boolean;
  end;

implementation

uses
  SysUtils;

{ Power-on state. With the mode register at 0 the MMU is disabled and
  addresses pass through. }
constructor TZ8010.Create;
begin
  inherited Create;
  Reset;
end;

procedure TZ8010.Reset;
var
  I: Integer;
begin
  for I := 0 to 63 do
  begin
    Desc[I].Base := 0;
    Desc[I].Limit := 0;
    Desc[I].Attr := 0;
  end;
  Mode := 0;
  Sar := 0;
  Dsc := 0;
  Vtr := 0;
  VSeg := 0;
  VOffHi := 0;
  ISeg := 0;
  IOffHi := 0;
  InstrSeg := 0;
  InstrOffHi := 0;
  BusStatus := 0;
  SegmentTrap := False;
  Rev := Rev + 1;
  for I := 0 to 63 do
  begin
    { No Rev has this value, so every cache entry is stale. }
    CRev[I, 0] := $FFFFFFFF;
    CRev[I, 1] := $FFFFFFFF;
  end;
end;

{ Whether this chip responds to the access: it must be enabled, the segment
  must be in its half of the 128, and the CPU mode must match if MST asks
  for that. }
function TZ8010.TranslateActive(Seg: LongWord; NsNormal: Boolean): Boolean; inline;
begin
  if (Mode and M_MSEN) = 0 then
    Exit(False);
  if Boolean((Seg shr 6) and 1) <> Boolean(Mode and M_URS <> 0) then
    Exit(False);
  if ((Mode and M_MST) <> 0) and (NsNormal <> Boolean(Mode and M_NMS <> 0)) then
    Exit(False);
  Result := True;
end;

{ Whether the offset lies inside the segment. A normal segment is valid
  from 0 up to its limit, a DIRW one from its limit up to the top. }
function TZ8010.Legal(Attr: Byte; Limit: Byte; Off: LongWord): Boolean; inline;
begin
  if (Attr and A_DIRW) <> 0 then
    Result := (256 * Limit <= Off) and (Off <= $FFFF)
  else
    Result := Off <= 256 * Limit + 255;
end;

{ The base is added to the high byte of the offset; the low byte passes
  straight through. }
function TZ8010.Phys(Base: Word; Off: LongWord): LongWord; inline;
begin
  Result := (((Base + (Off shr 8)) and $FFFF) shl 8) or (Off and $FF);
end;

procedure TZ8010.NoteInstruction(Seg, Off: LongWord);
begin
  InstrSeg := Seg and $7F;
  InstrOffHi := (Off shr 8) and $FF;
end;

{ not part of Translate: the strings used here would give every translation
  an exception frame }
procedure LogViolation(Seg, Off: LongWord; IsWrite: Boolean;
  Status, Flags: Byte; const D: TDesc);
begin
  if (GetEnvironmentVariable('C900_TRAPLOG') <> '') then
    WriteLn(StdErr, Format('[mmu] violation seg=%02x off=%04x write=%d status=%02x flags=%02x base=%04x limit=%02x attr=%02x',
      [Seg, Off, Ord(IsWrite), Status, Flags, D.Base, D.Limit, D.Attr]));
end;

{ The order of the work is: try the cache; if that fails, decide whether
  the MMU applies, reload the cache, check the attributes and limit, and
  then latch a violation, latch a warning, or mark the segment as used. }
function TZ8010.Translate(Seg, Off: LongWord; NsNormal, IsWrite,
  IsFetchOrRel, IsDma: Boolean; Status: Byte; out VtrFlags: Byte;
  out Suppress: Boolean): LongWord;
var
  D: TDesc;
  Flags: Byte;
begin
  Seg := Seg and $7F;
  Off := Off and $FFFF;
  VtrFlags := 0;
  Suppress := False;
  { fast path: cached descriptor for this (segment, NsNormal) at this
    revision }
  { The cached path does the same checks as the full one below. If any
    check fails, or if a write warning is due, it drops the entry and falls
    through, so that all the reporting is done in one place. }
  if (not IsDma) and (CRev[Seg and 63, Ord(NsNormal)] = Rev) then
  begin
    { The MMU is off or not translating for this segment, so the address
      passes through unchanged. }
    if (not CActive[Seg and 63, Ord(NsNormal)]) or
       (not CTrns[Seg and 63, Ord(NsNormal)]) then
      Exit((Seg shl 16) or Off);
    Flags := 0;
    if not Legal(CAttr[Seg and 63, Ord(NsNormal)],
                 CLimit[Seg and 63, Ord(NsNormal)], Off) then
      Flags := Flags or V_SLV;
    if IsWrite and ((CAttr[Seg and 63, Ord(NsNormal)] and A_RD) <> 0) then
      Flags := Flags or V_RDV;
    if NsNormal and ((CAttr[Seg and 63, Ord(NsNormal)] and A_SYS) <> 0) then
      Flags := Flags or V_SYSV;
    if (CAttr[Seg and 63, Ord(NsNormal)] and A_CPUI) <> 0 then
      Flags := Flags or V_CPUIV;
    { EXC is reported only if nothing else is wrong. }
    if (not IsFetchOrRel) and
       ((CAttr[Seg and 63, Ord(NsNormal)] and A_EXC) <> 0) and (Flags = 0) then
      Flags := Flags or V_EXCV;
    if Flags = 0 then
    begin
      { A write to the lowest block of a stack segment must produce a
        warning; leave that to the slow path. }
      if IsWrite and ((CAttr[Seg and 63, Ord(NsNormal)] and A_DIRW) <> 0) and
         (Off < 256 * CLimit[Seg and 63, Ord(NsNormal)] + 256) then
        CRev[Seg and 63, Ord(NsNormal)] := $FFFFFFFF
      else
      begin
        Desc[Seg and 63].Attr := Desc[Seg and 63].Attr or A_REF;
        if IsWrite then
          Desc[Seg and 63].Attr := Desc[Seg and 63].Attr or A_CHG;
        Exit(Phys(CBase[Seg and 63, Ord(NsNormal)], Off));
      end;
    end
    else
      CRev[Seg and 63, Ord(NsNormal)] := $FFFFFFFF;
  end;
  { This chip does not respond. Remember that too. }
  if not TranslateActive(Seg, NsNormal) then
  begin
    if not IsDma then
    begin
      CRev[Seg and 63, Ord(NsNormal)] := Rev;
      CActive[Seg and 63, Ord(NsNormal)] := False;
      CTrns[Seg and 63, Ord(NsNormal)] := False;
    end;
    Exit((Seg shl 16) or Off);
  end;
  { Enabled, but not translating. }
  if (Mode and M_TRNS) = 0 then
  begin
    if not IsDma then
    begin
      CRev[Seg and 63, Ord(NsNormal)] := Rev;
      CActive[Seg and 63, Ord(NsNormal)] := True;
      CTrns[Seg and 63, Ord(NsNormal)] := False;
    end;
    Exit((Seg shl 16) or Off);
  end;

  { A normal translation. Copy the descriptor and refill the cache with it. }
  D := Desc[Seg and 63];
  if not IsDma then
  begin
    CRev[Seg and 63, Ord(NsNormal)] := Rev;
    CActive[Seg and 63, Ord(NsNormal)] := True;
    CTrns[Seg and 63, Ord(NsNormal)] := True;
    CBase[Seg and 63, Ord(NsNormal)] := D.Base;
    CLimit[Seg and 63, Ord(NsNormal)] := D.Limit;
    CAttr[Seg and 63, Ord(NsNormal)] := D.Attr;
  end;

  { Collect everything that is wrong with the access. }
  Flags := 0;
  if not Legal(D.Attr, D.Limit, Off) then
    Flags := Flags or V_SLV;
  if IsWrite and ((D.Attr and A_RD) <> 0) then
    Flags := Flags or V_RDV;
  if NsNormal and ((D.Attr and A_SYS) <> 0) then
    Flags := Flags or V_SYSV;
  if (D.Attr and A_CPUI) <> 0 then
    Flags := Flags or V_CPUIV;
  { DMA is refused in silence: the access is suppressed, but nothing is
    latched and no trap is raised. CPUI does not concern it; DMAI does. }
  if IsDma then
  begin
    Result := Phys(D.Base, Off);
    Suppress := ((Flags and not V_CPUIV) <> 0) or ((D.Attr and A_DMAI) <> 0);
    Exit;
  end;
  if (not IsFetchOrRel) and ((D.Attr and A_EXC) <> 0) and (Flags = 0) then
    Flags := Flags or V_EXCV;

  { A violation: record it, ask for a trap and suppress the access. }
  if Flags <> 0 then
  begin
    if NsNormal then
      LogViolation(Seg, Off, IsWrite, Status, Flags, D);
    VtrFlags := LatchViolation(Seg, Off, Flags, NsNormal, IsWrite, Status);
    Result := Phys(D.Base, Off);
    Suppress := True;
    Exit;
  end;

  { A write to the last block of a downward-growing segment. The access is
    allowed, and the trap is a warning that lets the system extend the
    stack in time. }
  if IsWrite and ((D.Attr and A_DIRW) <> 0) and (Off < 256 * D.Limit + 256) then
  begin
    Desc[Seg and 63].Attr := Desc[Seg and 63].Attr or (A_REF or A_CHG);
    VtrFlags := LatchWarning(Seg, Off, NsNormal, IsWrite, Status);
    Result := Phys(D.Base, Off);
    Suppress := False;
    Exit;
  end;

  { A clean access. Mark the segment referenced and, for a write, changed. }
  Desc[Seg and 63].Attr := Desc[Seg and 63].Attr or A_REF;
  if IsWrite then
    Desc[Seg and 63].Attr := Desc[Seg and 63].Attr or A_CHG;
  Result := Phys(D.Base, Off);
end;

{ Record an access in the violation registers. The instruction's address is
  kept from the first violation, since that is the one to restart. The rest
  describes the latest. }
procedure TZ8010.Latch(Seg, Off: LongWord; Flags: Byte; NsNormal,
  IsWrite: Boolean; Status: Byte);
begin
  VSeg := Seg and $7F;
  VOffHi := (Off shr 8) and $FF;
  if (Vtr and V_ALL) = 0 then
  begin
    ISeg := InstrSeg;
    IOffHi := InstrOffHi;
  end;
  { Status lines, plus bits for "this was a read" and "normal mode". }
  BusStatus := Status and 7;
  if not IsWrite then
    BusStatus := BusStatus or $08;
  if NsNormal then
    BusStatus := BusStatus or $10;
  Vtr := Vtr or Flags;
end;

{ Latch a violation and ask for a trap. A second one before the first has
  been cleared also sets the FAIL bit, and once that is set no more traps
  are requested. }
function TZ8010.LatchViolation(Seg, Off: LongWord; Flags: Byte; NsNormal,
  IsWrite: Boolean; Status: Byte): Byte;
var
  Prior: Boolean;
begin
  Prior := (Vtr and V_ALL) <> 0;
  Latch(Seg, Off, Flags, NsNormal, IsWrite, Status);
  if (Vtr and V_FAIL) = 0 then
    SegmentTrap := True;
  if Prior then
  begin
    Vtr := Vtr or V_FAIL;
    Result := Flags or V_FAIL;
  end
  else
    Result := Flags;
end;

{ Latch a write warning. The first is a primary warning. While something is
  still latched, a second in system mode is a secondary warning (the
  handler's own stack is running out), and one in normal mode sets the fail
  flag. Latch has already set that flag when it is tested here, so the
  normal-mode case never asks for a trap. }
function TZ8010.LatchWarning(Seg, Off: LongWord; NsNormal, IsWrite: Boolean;
  Status: Byte): Byte;
var
  Prior: Boolean;
begin
  Prior := (Vtr and V_ALL) <> 0;
  if not Prior then
  begin
    Latch(Seg, Off, V_PWW, NsNormal, IsWrite, Status);
    SegmentTrap := True;
    Exit(V_PWW);
  end;
  if NsNormal then
  begin
    Latch(Seg, Off, V_FAIL, NsNormal, IsWrite, Status);
    if (Vtr and V_FAIL) = 0 then
      SegmentTrap := True;
    Vtr := Vtr or V_FAIL;
    Exit(V_FAIL);
  end;
  if (Vtr and V_SWW) = 0 then
  begin
    Vtr := Vtr or V_SWW;
    SegmentTrap := True;
    Exit(V_SWW);
  end;
  Result := 0;
end;

{ ---------------------------------------------------------- commands }

{ Commands that read or write descriptors move on afterwards, so that a
  loop can load the table through one port. $0B walks the bytes of one
  descriptor. $08 and $0C do the two bytes of a base, $0C then moving to
  the next descriptor. $0D and $0E go to the next descriptor. $0F (the
  default branch) walks the bytes and then the descriptors. }
procedure MmuAdvance(Z: TZ8010; Cmd: Byte);
begin
  case Cmd of
    $0B: Z.Dsc := (Z.Dsc + 1) and 3;
    $08, $0C:
      if (Z.Dsc and 1) <> 0 then
      begin
        Z.Dsc := 0;
        if Cmd = $0C then
          Z.Sar := (Z.Sar + 1) and 63;
      end
      else
        Z.Dsc := 1;
    $0D, $0E: Z.Sar := (Z.Sar + 1) and 63;
  else
    Z.Dsc := (Z.Dsc + 1) and 3;
    if Z.Dsc = 0 then
      Z.Sar := (Z.Sar + 1) and 63;
  end;
end;

{ The byte of the selected descriptor that DSC points at: base high, base
  low, limit, attributes. }
function DescByte(Z: TZ8010): Byte;
var
  D: TDesc;
begin
  D := Z.Desc[Z.Sar];
  case Z.Dsc and 3 of
    0: Result := (D.Base shr 8) and $FF;
    1: Result := D.Base and $FF;
    2: Result := D.Limit;
  else Result := D.Attr;
  end;
end;

{ Special I/O read: carry out a read command. }
function MmuCmdRead(Z: TZ8010; Cmd: Byte): Byte;
var
  D: TDesc;
begin
  if Cmd > $20 then
    raise EMmuCommandError.CreateFmt('bad MMU command %02x', [Cmd]);
  D := Z.Desc[Z.Sar];
  case Cmd of
    $00: Result := Z.Mode;  { mode }
    $01: Result := Z.Sar;  { segment address }
    $20: Result := Z.Dsc;  { descriptor selection counter }
    $02: Result := Z.Vtr;  { violation type }
    $03: Result := Z.VSeg;  { violation segment }
    $04: Result := Z.VOffHi;  { violation offset, high }
    $05: Result := Z.BusStatus;  { bus status }
    $06: Result := Z.ISeg;  { instruction segment }
    $07: Result := Z.IOffHi;  { instruction offset, high }
    $11, $13, $14, $15, $16:
      raise EMmuCommandError.CreateFmt('MMU command %02x is write-only', [Cmd]);
    $08, $0C:
      if (Z.Dsc and 1) <> 0 then  { base, a byte at a time }
        Result := D.Base and $FF
      else
        Result := (D.Base shr 8) and $FF;
    $09, $0D: Result := D.Limit;  { limit }
    $0A, $0E: Result := D.Attr;  { attributes }
    $0B, $0F: Result := DescByte(Z);  { whichever byte DSC selects }
  else
    raise EMmuCommandError.CreateFmt('unknown MMU command %02x', [Cmd]);
  end;
  { Only these commands step the pointers. }
  case Cmd of
    $08, $0B, $0C, $0D, $0E, $0F: MmuAdvance(Z, Cmd);
  end;
end;

{ Special I/O write. Every write counts as a change of mapping, so Rev
  moves on and all cached translations go stale. }
procedure MmuCmdWrite(Z: TZ8010; Cmd: Byte; Val: Byte);
var
  D: ^TDesc;
  I: Integer;
begin
  if Cmd > $20 then
    raise EMmuCommandError.CreateFmt('bad MMU command %02x', [Cmd]);
  Val := Val and $FF;
  Z.Rev := Z.Rev + 1;
  D := @Z.Desc[Z.Sar];
  case Cmd of
    $00: Z.Mode := Val;
    $01:
      begin
        Z.Sar := Val and 63;
        { Selecting a descriptor also starts again at its first byte. }
        Z.Dsc := 0;
      end;
    $20: Z.Dsc := Val and 3;
    $08, $0C:
      if (Z.Dsc and 1) <> 0 then
        D^.Base := (D^.Base and $FF00) or Val
      else
        D^.Base := (D^.Base and $00FF) or (Word(Val) shl 8);
    $09, $0D: D^.Limit := Val;
    $0A, $0E: D^.Attr := Val;
    $0B, $0F:
      case Z.Dsc and 3 of
        0: D^.Base := (D^.Base and $00FF) or (Word(Val) shl 8);
        1: D^.Base := (D^.Base and $FF00) or Val;
        2: D^.Limit := Val;
      else D^.Attr := Val;
      end;
    $11:
      begin
        { Reset the violation registers and withdraw the trap request. }
        Z.Vtr := 0;
        Z.VSeg := 0;
        Z.VOffHi := 0;
        Z.ISeg := 0;
        Z.IOffHi := 0;
        Z.BusStatus := 0;
        Z.SegmentTrap := False;
      end;
    $13: Z.Vtr := Z.Vtr and not V_SWW;  { clear the secondary write warning }
    $14: Z.Vtr := Z.Vtr and not V_FAIL;  { clear the fail flag }
    $15: for I := 0 to 63 do Z.Desc[I].Attr := Z.Desc[I].Attr or A_CPUI;  { set CPUI on every segment }
    $16: for I := 0 to 63 do Z.Desc[I].Attr := Z.Desc[I].Attr or A_DMAI;  { set DMAI on every segment }
  else
    raise EMmuCommandError.CreateFmt('unknown MMU command %02x', [Cmd]);
  end;
  case Cmd of
    $08, $0B, $0C, $0D, $0E, $0F: MmuAdvance(Z, Cmd);
  end;
end;

{ ---------------------------------------------------------- SIO bank }

constructor TZ8010SioBank.Create;
var
  I: Integer;
begin
  inherited Create;
  for I := 0 to 255 do
  begin
    ByLow[I] := nil;
    Names[I] := '';
  end;
end;

{ Attach an MMU at a low port byte. The same chip can be attached at more
  than one. }
procedure TZ8010SioBank.AttachMmu(Mmu: TZ8010; PortLow: Byte; const Name: string);
begin
  if ByLow[PortLow] <> nil then
    raise EMachineError.CreateFmt('MMU already attached at port-low %02x',
      [PortLow]);
  ByLow[PortLow] := Mmu;
  if Name <> '' then
    Names[PortLow] := Name
  else
    Names[PortLow] := 'Z8010@' + IntToHex(PortLow, 2);
end;

function TZ8010SioBank.RangeLo: LongWord;
begin
  Result := 0;
end;

{ The bank covers every port, so it must be the last device on the bus. }
function TZ8010SioBank.RangeHi: LongWord;
begin
  Result := $FFFF;
end;

{ Split a port number into the MMU (low byte) and the command (high byte).
  False if no MMU is there. Reaching an MMU with ordinary IN and OUT is an
  error in the guest's code or in the emulator, so it stops the run. }
function TZ8010SioBank.Decode(Mode, Addr: LongWord; out Mmu: TZ8010;
  out Name: string; out Cmd: Byte): Boolean;
begin
  Result := False;
  Mmu := ByLow[Addr and $FF];
  if Mmu = nil then
    Exit;
  Name := Names[Addr and $FF];
  if Mode <> 1 then
    raise EMachineError.CreateFmt(
      '%s: Special I/O device addressed via standard I/O (mode %d, port %04x)',
      [Name, Mode, Addr]);
  Cmd := (Addr shr 8) and $FF;
  if Cmd > $20 then
    raise EMachineError.CreateFmt(
      '%s: command byte %02x exceeds the Z8010 command space (port %04x)',
      [Name, Cmd, Addr]);
  Result := True;
end;

function TZ8010SioBank.Read(Mode, Addr: LongWord): Byte;
var
  Mmu: TZ8010;
  N: string;
  Cmd: Byte;
begin
  if not Decode(Mode, Addr, Mmu, N, Cmd) then
    Exit(0);
  Result := MmuCmdRead(Mmu, Cmd) and $FF;
end;

procedure TZ8010SioBank.Write(Mode, Addr: LongWord; Value: Byte);
var
  Mmu: TZ8010;
  N: string;
  Cmd: Byte;
begin
  if Decode(Mode, Addr, Mmu, N, Cmd) then
    MmuCmdWrite(Mmu, Cmd, Value and $FF);
end;

function TZ8010SioBank.ReadW(Mode, Addr: LongWord): Word;
var
  Mmu: TZ8010;
  N: string;
  Cmd: Byte;
begin
  if not Decode(Mode, Addr, Mmu, N, Cmd) then
    Exit(0);
  raise EMachineError.CreateFmt('%s: word read from byte-wide MMU port %04x',
    [N, Addr]);
end;

procedure TZ8010SioBank.WriteW(Mode, Addr: LongWord; Value: Word);
var
  Mmu: TZ8010;
  N: string;
  Cmd: Byte;
begin
  if Decode(Mode, Addr, Mmu, N, Cmd) then
    raise EMachineError.CreateFmt('%s: word write to byte-wide MMU port %04x',
      [N, Addr]);
end;

end.

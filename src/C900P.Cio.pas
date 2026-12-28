{$mode objfpc}{$H+}{$B+}
unit C900P.Cio;

{ Z8036 CIO parallel/counter-timer ports, Tier 2 (spec 01 section 6.1;
  ports c900/cio.py). Register file behind the reset latch (every
  register except the MICR reads 0x00 until the MICR is written with
  bit 0 clear), the CIO1 keyboard channel (PACS 0x0011 / PADATA
  0x001B / PCDATA 0x001F), the CT3 counter-timer with command-nibble
  semantics, and the machine-layer interrupt model (PA + CT3). CIO2
  attaches AROUND the MMU SIO port-lows 0xF8/0xFC.

  Key release (break): Release queues a break event. The keyboard MCU
  reports releases with bit 7 of the scan code set [S: PyReveng3
  examples/CBM900/example_kbd.py], so PADATA hands code or $80, and
  PCDATA bit 2 (AUX_BREAK) reads 1 while a break is latched, 0 for a
  make [C: the Coherent kernel's Port A ISR ANDs port $001F with $04
  for its make/break flag (kernel 3E:252E) and strips PADATA bit 7
  (3E:2540); the ROM getchar accepts a key only with bit 2 clear].
  How the MCU's byte reaches PA7/PC2 on the board is [TBD]; both
  readers agree on this contract. Docs/07 s15.7 of the Python oracle.
}

interface

uses
  Classes, C900P.Bus, C900P.Vi;

const
  { Port ranges of the two CIO chips. Registers sit on odd ports, two
    apart. }
  CIO1_LO = $0000;
  CIO1_HI = $007F;
  CIO2_LO = $0080;
  CIO2_HI = $00FF;

  { Register numbers, from the port number divided by 2. }
  REG_MICR   = $00;  { master interrupt control }
  REG_PAIV   = $02;  { port A interrupt vector }
  REG_CTIV   = $04;  { counter/timer interrupt vector }
  REG_PACS   = $08;  { port A command and status }
  REG_CSC    = $0C;  { counter/timer 3 command and status }
  REG_PADATA = $0D;  { port A data }
  REG_PCDATA = $0F;  { port C data }
  REG_TC_MSB = $1A;  { counter/timer 3 time constant, high byte }
  REG_TC_LSB = $1B;  { and low byte }
  REG_CT3MODE = $1E;  { counter/timer 3 mode }

  MICR_MIE   = $80;  { master interrupt enable }
  MICR_CTVIS = $04;  { the timer vector includes status, so its low bits vary }
  { Command and status register bits. }
  CS_IUS  = $80;  { interrupt under service }
  CS_IE   = $40;  { interrupt enable }
  CS_IP   = $20;  { interrupt pending }
  CS_GCB  = $04;  { gate command bit: the timer may count }
  CS_TCB  = $02;  { trigger command bit: start the timer }
  MODE_CONT = $80;  { continuous: reload at the end of each count }
  MODE_REB  = $04;  { retrigger enable: a trigger restarts a running timer }

  KEY_READY  = $02;
  AUX_ACCEPT = $00;  { PCDATA value for a key going down }
  AUX_BREAK  = $04;   { PCDATA bit 2: the latched key is a release [C] }
  KEY_BREAK  = $80;   { break code = make code or $80 [S: PyReveng3] }

  { The keyboard registers' port numbers, for the tests. }
  KBD_STATUS = $0011;
  KBD_DATA   = $001B;
  KBD_AUX    = $001F;

  { Bounds on the emulated clock tick, in CPU steps. The real tick is 100
    Hz; these stop an odd time constant from flooding the guest with
    interrupts or stopping its clock. }
  TICK_MIN = 2000;
  TICK_MAX = 60000;

var
  { Turbo: the CT3 period in steps is multiplied by this, so the guest
    gets this many times the instructions per clock tick (per guest
    second). 1 is the real machine; set by c900p --turbo N. }
  CioTickScale: LongWord = 1;
  { The CPU clock against the C900's 6 MHz, in thousandths: at 10 MHz
    (1667) the CPU runs 10/6 the instructions per clock tick.  1000 is
    the shipped machine; set by c900p --cpu-clock MHZ. }
  CioClockPermille: LongWord = 1000;

type
  { One Z8036. The C900 has two; only the first has the keyboard. Only what
    the ROM and Coherent use is modelled: the registers, the keyboard
    channel and counter/timer 3. }
  TZ8036CIO = class(TBusDevice, IViSource)
  public
    Name: string;  { name for messages }
    Keyboard: Boolean;  { this chip has the keyboard channel }
    Regs: array[0..63] of Byte;  { the register file }
    Writes: array[0..255] of Byte;  { last value written to each port, for the tests }
    WritesSet: array[0..255] of Boolean;  { which ports have been written }
    InReset: Boolean;  { held in reset until MICR is written }
    Ct3Running: Boolean;  { counter/timer 3 has been triggered }
    Ct3Accum: LongWord;  { steps since the last tick }
    { the last period worked out, and what it was worked out from (one
      compare per step instead of a multiply and divide) }
    FPerTc, FPerScale, FPerClock, FPeriod: LongWord;
    constructor Create(const AName: string; AKeyboard: Boolean);
    { Queue key events. The "characters" are scan codes, not ASCII; see
      C900P.Keyboard. }
    procedure Press(Key: Char);
    procedure Release(Key: Char);
    procedure TypeStr(const S: string);
    { True while a key is waiting for the guest to read it. }
    function KeyPending: Boolean;
    { Let N CPU steps of time pass for the timer. }
    procedure TickSteps(N: LongWord);
    { IViSource }
    function PaInterrupt: Integer;
    function Ct3Interrupt: Integer;
    function RxbInt: Boolean;
    function SccVector: Integer;
    function ViPending: Boolean;
    function Pending: Boolean;
    function NeedsTick: Boolean;
    procedure ClearVi;
    procedure Tick;
    { TBusDevice }
    function RangeLo: LongWord; override;
    function RangeHi: LongWord; override;
    function Read(Mode, Addr: LongWord): Byte; override;
    procedure Write(Mode, Addr: LongWord; Value: Byte); override;
  private
    FLo, FHi: LongWord;
    FQueue: array of Word;   { scan code, KEY_QUEUED_BREAK = a release }
    Latched: Byte;  { scan code now on offer in PADATA }
    Ready: Boolean;  { it has not been read yet }
    LatchedBreak: Boolean;  { it is a key release }
    procedure Enqueue(Code: Byte; IsBreak: Boolean);
    procedure Poll;
  end;

function CioApplyCommand(Cs, V: Byte): Byte;

implementation

uses
  SysUtils, C900P.Cpu.K;

const
  { Marks a release in FQueue, above the 7-bit scan code. }
  KEY_QUEUED_BREAK = $100;

{ Writing to a command and status register does not store the value. Its
  top three bits are a command that sets or clears one of the status flags.
  Returns the new contents. }
function CioApplyCommand(Cs, V: Byte): Byte;
var
  Cmd: Byte;
begin
  Cmd := (V shr 5) and $07;
  case Cmd of
    1: Cs := Cs and not (CS_IP or CS_IUS);  { clear IP and IUS }
    2: Cs := Cs or CS_IUS;  { set IUS }
    3: Cs := Cs and not CS_IUS;  { clear IUS }
    4: Cs := Cs or CS_IP;  { set IP }
    5: Cs := Cs and not CS_IP;  { clear IP }
    6: Cs := Cs or CS_IE;  { set IE }
    7: Cs := Cs and not CS_IE;  { clear IE }
  end;
  Result := Cs;
end;

constructor TZ8036CIO.Create(const AName: string; AKeyboard: Boolean);
var
  I: Integer;
begin
  inherited Create;
  Name := AName;
  Keyboard := AKeyboard;
  for I := 0 to 63 do
    Regs[I] := 0;
  for I := 0 to 255 do
  begin
    Writes[I] := 0;
    WritesSet[I] := False;
  end;
  InReset := True;
  Ct3Running := False;
  Ct3Accum := 0;
  SetLength(FQueue, 0);
  Latched := 0;
  Ready := False;
  LatchedBreak := False;
  if AKeyboard then
  begin
    FLo := CIO1_LO;
    FHi := CIO1_HI;
  end
  else
  begin
    FLo := CIO2_LO;
    FHi := CIO2_HI;
  end;
end;

procedure TZ8036CIO.Enqueue(Code: Byte; IsBreak: Boolean);
begin
  if not Keyboard then
    raise EMachineError.Create(Name + ' has no keyboard channel');
  SetLength(FQueue, Length(FQueue) + 1);
  if IsBreak then
    FQueue[High(FQueue)] := (Code and $7F) or KEY_QUEUED_BREAK
  else
    FQueue[High(FQueue)] := Code and $7F;
  { Offer it at once if nothing else is waiting. }
  Poll;
end;

procedure TZ8036CIO.Press(Key: Char);
begin
  Enqueue(Ord(Key), False);
end;

procedure TZ8036CIO.Release(Key: Char);
begin
  Enqueue(Ord(Key), True);
end;

procedure TZ8036CIO.TypeStr(const S: string);
var
  I: Integer;
begin
  for I := 1 to Length(S) do
    Press(S[I]);
end;

function TZ8036CIO.KeyPending: Boolean;
begin
  Result := Ready;
end;

{ If the latch is free, move the next key into it and set the interrupt
  pending flag. Called only when a key is queued, not when one is read, so
  a second queued key waits for the next Enqueue. TKeyFeeder avoids that by
  sending one at a time. }
procedure TZ8036CIO.Poll;
begin
  if (Length(FQueue) > 0) and (not Ready) then
  begin
    LatchedBreak := (FQueue[0] and KEY_QUEUED_BREAK) <> 0;
    Latched := FQueue[0] and $7F;
    if LatchedBreak then
      Latched := Latched or KEY_BREAK;
    if Length(FQueue) > 1 then
      Move(FQueue[1], FQueue[0], (Length(FQueue) - 1) * SizeOf(Word));
    SetLength(FQueue, Length(FQueue) - 1);
    Ready := True;
    Regs[REG_PACS] := Regs[REG_PACS] or CS_IP;
  end;
end;

{ Advance counter/timer 3. When a period has passed, its interrupt pending
  flag is set, which is the system's clock tick. }
procedure TZ8036CIO.TickSteps(N: LongWord);
var
  Tc, Period: LongWord;
begin
  if not (Ct3Running and ((Regs[REG_CT3MODE] and MODE_CONT) <> 0)) then
    Exit;
  Tc := (LongWord(Regs[REG_TC_MSB]) shl 8) or Regs[REG_TC_LSB];
  if (Tc <> FPerTc) or (CioTickScale <> FPerScale) or
     (CioClockPermille <> FPerClock) or (FPeriod = 0) then
  begin
    { The timer counts at a different rate from CPU steps. Half the time
      constant is the approximation used here. }
    Period := Tc shr 1;
    if Period < TICK_MIN then
      Period := TICK_MIN
    else if Period > TICK_MAX then
      Period := TICK_MAX;
    Period := Period * CioTickScale;
    if CioClockPermille <> 1000 then
      Period := (QWord(Period) * CioClockPermille + 500) div 1000;
    FPerTc := Tc;
    FPerScale := CioTickScale;
    FPerClock := CioClockPermille;
    FPeriod := Period;
  end
  else
    Period := FPeriod;
  Ct3Accum := Ct3Accum + N;
  if Ct3Accum >= Period then
  begin
    Ct3Accum := 0;
    Regs[REG_CSC] := Regs[REG_CSC] or CS_IP;
  end;
end;

{ The vector for a pending keyboard interrupt, or -1. An interrupt needs
  all three: pending, enabled for the port, and enabled for the chip. }
function TZ8036CIO.PaInterrupt: Integer;
var
  Cs: Byte;
begin
  Cs := Regs[REG_PACS];
  if ((Cs and CS_IP) <> 0) and ((Cs and CS_IE) <> 0) and
     ((Regs[REG_MICR] and MICR_MIE) <> 0) then
    Result := Regs[REG_PAIV] and $FF
  else
    Result := -1;
end;

function TZ8036CIO.Ct3Interrupt: Integer;
var
  Cs, Vec: Byte;
begin
  Cs := Regs[REG_CSC];
  if ((Cs and CS_IP) <> 0) and ((Cs and CS_IE) <> 0) and
     ((Regs[REG_MICR] and MICR_MIE) <> 0) then
  begin
    Vec := Regs[REG_CTIV] and $FF;
    { With status included in the vector, counter/timer 3 is identified by
      zeros in the low bits. }
    if (Regs[REG_MICR] and MICR_CTVIS) <> 0 then
      Vec := Vec and $F8;
    Result := Vec;
  end
  else
    Result := -1;
end;

{ Sources this chip does not have. }
function TZ8036CIO.RxbInt: Boolean;
begin
  Result := False;
end;

function TZ8036CIO.SccVector: Integer;
begin
  Result := -1;
end;

function TZ8036CIO.ViPending: Boolean;
begin
  Result := False;
end;

function TZ8036CIO.NeedsTick: Boolean;
begin
  Result := True;
end;

function TZ8036CIO.Pending: Boolean;
var
  Cs: Byte;
begin
  { exact OR of (PaInterrupt >= 0) and (Ct3Interrupt >= 0), inlined to
    keep the per-step board poll at one interface call per device }
  Cs := Regs[REG_PACS];
  if ((Cs and CS_IP) <> 0) and ((Cs and CS_IE) <> 0) and
     ((Regs[REG_MICR] and MICR_MIE) <> 0) then
    Exit(True);
  Cs := Regs[REG_CSC];
  Result := ((Cs and CS_IP) <> 0) and ((Cs and CS_IE) <> 0) and
            ((Regs[REG_MICR] and MICR_MIE) <> 0);
end;

procedure TZ8036CIO.ClearVi;
begin
end;

procedure TZ8036CIO.Tick;
begin
  TickSteps(1);
end;



function TZ8036CIO.RangeLo: LongWord;
begin
  Result := FLo;
end;

function TZ8036CIO.RangeHi: LongWord;
begin
  Result := FHi;
end;

{ Registers sit on odd ports, so the port number halved gives the register. }
function TZ8036CIO.Read(Mode, Addr: LongWord): Byte;
var
  Reg: Byte;
begin
  Reg := (Addr shr 1) and $3F;
  { Reading the key takes it: the latch is emptied and the interrupt
    withdrawn. }
  if (Reg = REG_PADATA) and Keyboard then
  begin
    if Ready then
    begin
      Result := Latched;
      Ready := False;
      Latched := 0;
      LatchedBreak := False;
      Regs[REG_PACS] := Regs[REG_PACS] and not CS_IP;
      Exit;
    end;
    Result := Regs[Reg];
    Exit;
  end;
  { The make or break flag of the waiting key. This must be read before
    PADATA. }
  if (Reg = REG_PCDATA) and Keyboard then
  begin
    if Ready then
    begin
      { bit 2: 0 = make (accept), 1 = break [C: kernel ISR] }
      if LatchedBreak then
        Result := AUX_BREAK
      else
        Result := AUX_ACCEPT;
    end
    else
      Result := Regs[Reg];
    Exit;
  end;
  { Until reset is released, only MICR can be read. }
  if InReset and (Reg <> REG_MICR) then
    Result := $00
  else
    Result := Regs[Reg];
end;

procedure TZ8036CIO.Write(Mode, Addr: LongWord; Value: Byte);
var
  Reg: Byte;
  Cs: Byte;
begin
  Value := Value and $FF;
  Reg := (Addr shr 1) and $3F;
  { Keep a record for the tests. }
  Writes[Addr and $FF] := Value;
  WritesSet[Addr and $FF] := True;
  { MICR bit 0 is the reset bit; writing it as 0 releases the chip. }
  if Reg = REG_MICR then
  begin
    if (Value and $01) = 0 then
      InReset := False;
    Regs[REG_MICR] := Value;
    Exit;
  end;
  if (Reg = REG_PACS) and Keyboard then
  begin
    Regs[REG_PACS] := CioApplyCommand(Regs[REG_PACS], Value);
    Exit;
  end;
  { Counter/timer 3 control. On top of the flag commands, GCB is stored as
    written, and TCB starts the timer. }
  if Reg = REG_CSC then
  begin
    Cs := CioApplyCommand(Regs[REG_CSC], Value);
    Cs := (Cs and not CS_GCB) or (Value and CS_GCB);
    if (Value and CS_TCB) <> 0 then
      if (not Ct3Running) or ((Regs[REG_CT3MODE] and MODE_REB) <> 0) then
      begin
        Ct3Running := True;
        Ct3Accum := 0;
      end;
    Regs[REG_CSC] := Cs;
    Exit;
  end;
  Regs[Reg] := Value;
end;

end.

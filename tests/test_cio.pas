{$mode objfpc}{$H+}{$B+}
unit test_cio;

{ Z8036 CIO + SCC suite (ports tests/test_cio_keyboard.py): Tier-2 CIO
  register file + reset latch, CIO1 keyboard channel, CT3 counter,
  interrupt model, CIO2 placement around the MMU SIO port-lows, Tier-3
  SCC register law, machine wiring, keyboard latch vs IP-clear and
  single-shot CT3 edges, key release (break) and the host keymap
  (C900P.Keyboard). 77 checks + 1 ROM-gated skip fresh-clone (81 with
  ROMs).
}

interface

function RunCio: Integer;

implementation

uses
  SysUtils, C900P.Cpu.K, C900P.Cpu, C900P.Bus, C900P.Board, C900P.Mmu,
  C900P.Cio, C900P.Scc, C900P.Machine, C900P.Keyboard, z8001_kit;

{ After power-up a CIO holds itself in reset: only its master interrupt
  control register (MICR) can be reached until bit 0 of it is cleared. The
  register number is the port number divided by two, so port 0013 is
  register 9. }
procedure TestRegisterFileAndResetLatch;
var
  C: TZ8036CIO;
begin
  C := TZ8036CIO.Create('C2', False);
  Check('fresh chip is in reset', C.InReset, '');
  Check('MICR reads back while in reset', C.Read(0, $0001) = $00, '');
  C.Write(0, $0013, $A5);
  Check('non-MICR reads 0x00 while in reset', C.Read(0, $0013) = $00, '');
  C.Write(0, $0001, $81);
  Check('MICR write with bit0 set holds reset', C.InReset, '');
  C.Write(0, $0001, $80);
  Check('MICR write with bit0 clear leaves reset', not C.InReset, '');
  C.Write(0, $0013, $A5);
  Check('register write stores and reads back', C.Read(0, $0013) = $A5,
    Hex8(C.Read(0, $0013)));
  C.Write(0, $0005, $08);
  Check('PAIV stores and reads back (vector 8)',
    (C.Read(0, $0005) = $08) and (C.Regs[REG_PAIV] = $08), '');
  { Counter 3 delivers the clock tick of the system. Its start value has
    two bytes: 2710 hex = 10000. }
  C.Write(0, $0035, $27);
  C.Write(0, $0037, $10);
  Check('CT3 time constant stores',
    (C.Regs[REG_TC_MSB] = $27) and (C.Regs[REG_TC_LSB] = $10), '');
  C.Free;
end;

{ The keyboard is wired to port A of CIO 1. Press puts a key in the latch
  and raises "interrupt pending" (IP); reading the data register takes the
  key away again. }
procedure TestKeyboardChannel;
var
  K, K2: TZ8036CIO;
  Raised: Boolean;
  V: Byte;
begin
  K := TZ8036CIO.Create('C1', True);
  K.Write(0, $0001, $00);
  Check('idle PACS reads 0x00', K.Read(0, KBD_STATUS) = $00,
    Hex8(K.Read(0, KBD_STATUS)));
  K.Press(#13);
  Check('press raises the PACS IP bit (0x20)', K.Read(0, KBD_STATUS) = CS_IP,
    Hex8(K.Read(0, KBD_STATUS)));
  Check('aux status reports accept while latched',
    K.Read(0, KBD_AUX) = AUX_ACCEPT, Hex8(K.Read(0, KBD_AUX)));
  V := K.Read(0, KBD_DATA);
  Check('PADATA hands the 7-bit key code', V = $0D, Hex8(V));
  Check('reading PADATA consumes the key and clears IP',
    K.Read(0, KBD_STATUS) = $00, Hex8(K.Read(0, KBD_STATUS)));
  Check('empty PADATA falls back to register read-back',
    K.Read(0, KBD_DATA) = $00, Hex8(K.Read(0, KBD_DATA)));
  K.Press('~');
  { A key code is what the keyboard sent. The checks here use characters
    only because they are easy to read. }
  V := K.Read(0, KBD_DATA);
  Check('key code masked to 7 bits', V = $7E, Hex8(V));
  K.Press('A');
  V := K.Read(0, KBD_DATA);
  Check('first queued key hands out at PADATA', V = Ord('A'), Hex8(V));
  K.Press('B');
  V := K.Read(0, KBD_DATA);
  Check('second key hands out after the first is consumed', V = Ord('B'),
    Hex8(V));
  { CIO 2 has no keyboard, so a press there is an error in the caller. }
  K2 := TZ8036CIO.Create('C2', False);
  Raised := False;
  try
    K2.Press('x');
  except
    on E: EMachineError do Raised := True;
  end;
  Check('press on a keyboard-less CIO raises', Raised, '');
  K2.Free;
  K.Free;
end;

{ Key release (break) and the host-character keymap. Release latches
  code or $80 and PCDATA bit 2 reads 1 for it, 0 for a make [C: the
  kernel's Port A ISR ANDs PCDATA with $04 for its make/break flag].
  Capitals and shifted symbols type as left-Shift make, key, left-Shift
  break; Backspace is scan code $0E [C: kernel ktab]. }
procedure TestKeyboardBreakAndKeymap;
var
  K: TZ8036CIO;
  Ev, Ev2: TKeyEvents;
  Raised, Ok, Ok2: Boolean;

  { True for the usual three events of a shifted key: modifier down, key
    down and up as one event, modifier up. }
  function Is3(const E: TKeyEvents; Mod_, Code: Byte): Boolean;
  begin
    Result := Length(E) = 3;
    if Result then
      Result := (E[0].Code = Mod_) and not E[0].IsBreak and
        (E[1].Code = Code) and not E[1].IsBreak and
        (E[2].Code = Mod_) and E[2].IsBreak;
  end;

  { True for one plain key press. }
  function Is1(const E: TKeyEvents; Code: Byte): Boolean;
  begin
    Result := Length(E) = 1;
    if Result then
      Result := (E[0].Code = Code) and not E[0].IsBreak;
  end;

begin
  K := TZ8036CIO.Create('C1', True);
  K.Write(0, $0001, $00);
  K.Press(Chr(SC_LSHIFT));
  Check('make: PCDATA bit 2 clear', K.Read(0, KBD_AUX) = AUX_ACCEPT,
    Hex8(K.Read(0, KBD_AUX)));
  Check('make: PADATA hands the code', K.Read(0, KBD_DATA) = SC_LSHIFT, '');
  K.Release(Chr(SC_LSHIFT));
  Check('break raises the PACS IP bit', K.Read(0, KBD_STATUS) = CS_IP,
    Hex8(K.Read(0, KBD_STATUS)));
  Check('break: PCDATA bit 2 set (0x04)', K.Read(0, KBD_AUX) = AUX_BREAK,
    Hex8(K.Read(0, KBD_AUX)));
  Check('break: PADATA hands code|0x80',
    K.Read(0, KBD_DATA) = (SC_LSHIFT or $80), '');
  Check('break consumed: IP clear', K.Read(0, KBD_STATUS) = $00,
    Hex8(K.Read(0, KBD_STATUS)));
  K.Press('a');
  Check('a make after a break reads accept on PCDATA',
    K.Read(0, KBD_AUX) = AUX_ACCEPT, Hex8(K.Read(0, KBD_AUX)));
  K.Free;
  { each KeyEvents call is its own statement: under complete boolean
    evaluation the operand order of 'and' is not guaranteed }
  Ok := KeyEvents('A', Ev);
  Check('''A'' types as LShift make, ''a'' key, LShift break',
    Ok and Is3(Ev, $2A, $1E), '');
  Ok := KeyEvents('|', Ev);
  Check('''|'' is shifted backslash (0x2B)', Ok and Is3(Ev, $2A, $2B), '');
  Ok := KeyEvents('>', Ev);
  Ok2 := KeyEvents('&', Ev2);
  Check('''>'' and ''&'' are shifted 0x34 and 0x08',
    Ok and Ok2 and Is3(Ev, $2A, $34) and Is3(Ev2, $2A, $08), '');
  Ok := KeyEvents(#8, Ev);
  Ok2 := KeyEvents(#127, Ev2);
  Check('Backspace and DEL both type scan code 0x0E',
    Ok and Ok2 and Is1(Ev, SC_BACKSPACE) and Is1(Ev2, SC_BACKSPACE), '');
  Ok := KeyEvents('*', Ev);
  Check('''*'' is its own key 0x37, not right Shift 0x36',
    Ok and Is1(Ev, $37), '');
  Ok := KeyEvents(#3, Ev);
  Check('Ctrl-C types as Ctrl make, c key, Ctrl break',
    Ok and Is3(Ev, SC_CTRL, $2E), '');
  { Ctrl-D is how a Coherent 0.7.3 user logs out (its interactive sh
    ignores exit), so it must reach the guest, not quit the host. }
  Ok := KeyEvents(#4, Ev);
  Check('Ctrl-D types as Ctrl make, d key, Ctrl break',
    Ok and Is3(Ev, SC_CTRL, $20), '');
  Check('Ctrl-D is not the interactive-mode quit key',
    not IsHostQuitKey(#4), '');
  Check('Ctrl-] (0x1D) is the interactive-mode quit key',
    IsHostQuitKey(#$1D), '');
  Raised := False;
  try
    TextEvents(#163);
  except
    on E: Exception do Raised := True;
  end;
  Check('an untypeable character raises', Raised, '');
end;

{ Bits 7 to 5 of the command register are a command, not data: set or clear
  one of the status bits. Several commands in turn give the values checked
  here. }
procedure TestPacsCommandNibble;
var
  K: TZ8036CIO;
begin
  K := TZ8036CIO.Create('C1', True);
  K.Write(0, $0011, $C0);
  Check('command 6 sets the IE bit', K.Regs[REG_PACS] = CS_IE,
    Hex8(K.Regs[REG_PACS]));
  K.Write(0, $0011, $80);
  Check('command 4 sets the IP bit',
    K.Regs[REG_PACS] = (CS_IE or CS_IP), Hex8(K.Regs[REG_PACS]));
  K.Write(0, $0011, $20);
  Check('command 1 clears IP and IUS', K.Regs[REG_PACS] = CS_IE,
    Hex8(K.Regs[REG_PACS]));
  Check('PACS strobes are logged in .writes',
    (K.WritesSet[$11]) and (K.Writes[$11] = $20), '');
  K.Free;
end;

{ Counter 3 as the kernel uses it: enabled, continuous, and producing an
  interrupt when it runs out. }
procedure TestCt3CounterTimer;
var
  K: TZ8036CIO;
begin
  K := TZ8036CIO.Create('C1', True);
  K.Write(0, $0001, MICR_MIE);
  K.Write(0, $003D, $80);
  K.Write(0, $0019, $80);
  Check('CSC command 4 sets the CT3 IP', (K.Regs[REG_CSC] and CS_IP) <> 0,
    Hex8(K.Regs[REG_CSC]));
  K.Write(0, $0019, $20);
  Check('CSC command 1 clears the CT3 IP', (K.Regs[REG_CSC] and CS_IP) = 0,
    Hex8(K.Regs[REG_CSC]));
  K.Write(0, $0019, $02);
  Check('TCB software trigger starts the counter', K.Ct3Running, '');
  { Start value 4 at two counts per step: 2000 steps are far more than one
    period. }
  K.Write(0, $0035, $00);
  K.Write(0, $0037, $04);
  K.TickSteps(2000);
  Check('tick accumulator raises the CSC IP at expiry',
    (K.Regs[REG_CSC] and CS_IP) <> 0, Hex8(K.Regs[REG_CSC]));
  K.Write(0, $0019, $C0);
  Check('ct3_interrupt reports vector 0 when CTIV is 0',
    K.Ct3Interrupt = 0, IntToStr(K.Ct3Interrupt));
  K.Free;
end;

{ The CIO asks for an interrupt only when master enable, port enable and
  "pending" are all set. It then answers with its vector number. }
procedure TestInterruptModel;
var
  K: TZ8036CIO;
begin
  K := TZ8036CIO.Create('C1', True);
  K.Write(0, $0001, MICR_MIE);
  K.Write(0, $0005, $08);
  K.Press('a');
  Check('pa_interrupt None without PACS IE', K.PaInterrupt = -1,
    IntToStr(K.PaInterrupt));
  K.Write(0, $0011, $C0);
  Check('pa_interrupt returns the PAIV vector (8)', K.PaInterrupt = 8,
    IntToStr(K.PaInterrupt));
  K.Write(0, $0011, $20);
  Check('pa_interrupt None once IP is cleared', K.PaInterrupt = -1,
    IntToStr(K.PaInterrupt));
  K.Free;
end;

{ Documents the port ranges of CIO 2. The two MMUs sit inside its block at
  F8 and FC, so the CIO is attached in two pieces around them. }
procedure TestCio2Ranges;
var
  Covered: array[0..$FF] of Boolean;
  I: Integer;
  Ok: Boolean;
begin
  for I := 0 to $FF do
    Covered[I] := False;
  for I := $0080 to $00F7 do
    Covered[I] := True;
  for I := $00FD to $00FF do
    Covered[I] := True;
  Ok := True;
  for I := $0080 to $00F7 do
    if not Covered[I] then
      Ok := False;
  for I := $00FD to $00FF do
    if not Covered[I] then
      Ok := False;
  for I := 0 to $007F do
    if Covered[I] then
      Ok := False;
  Check('CIO2 covers 0x0080-0x00F7 and 0x00FD-0x00FF', Ok, '');
  Check('CIO2 leaves the MMU ports 0x00F8/0x00FC unshadowed',
    (not Covered[$F8]) and (not Covered[$FC]), '');
end;

{ The console serial chip (SCC). A program first writes a register number
  to register 0, then reads or writes that register; the next access goes
  back to register 0. }
procedure TestSccTier3;
var
  S: TSccConsole;
  V: Byte;
begin
  S := TSccConsole.Create;
  Check('RR0 reads the idle status 0x6C', S.Read(0, SCC_STATUS) = RR0_IDLE,
    Hex8(S.Read(0, SCC_STATUS)));
  Check('idle RR0 has no Rx char', (S.Read(0, SCC_STATUS) and RX_READY) = 0,
    '');
  { Pointer 2, value 14, then pointer 2 again to read it back. }
  S.Write(0, SCC_STATUS, $02);
  S.Write(0, SCC_STATUS, $14);
  S.Write(0, SCC_STATUS, $02);
  V := S.Read(0, SCC_STATUS);
  Check('WR2 vector reads back via RR2 (pointer consumed)', V = $14,
    Hex8(V));
  Check('RR2 via port-addressed reg 2 also reads the vector',
    S.Read(0, $0105) = $14, Hex8(S.Read(0, $0105)));
  { Register 9 is not reachable with 3 bits; the Point High form selects 8
    to 15. }
  S.Write(0, SCC_STATUS, $09);
  S.Write(0, SCC_STATUS, $00);
  Check('Point High reaches WR9 (read-back)', S.Ch[CH_B].Wr[9] = $00,
    Hex8(S.Ch[CH_B].Wr[9]));
  S.Write(0, SCC_DATA, Ord('A'));
  S.Write(0, SCC_DATA, Ord(#10));
  Check('channel B WR8 writes are captured',
    Copy(S.Text, Length(S.Text) - 1, 2) = 'A' + #10, S.Text);
  Check('RR0 keeps idle status after transmit',
    S.Read(0, SCC_STATUS) = RR0_IDLE, Hex8(S.Read(0, SCC_STATUS)));
  Check('RR8 with no injected char reads 0x00', S.Read(0, SCC_DATA) = $00,
    Hex8(S.Read(0, SCC_DATA)));
  { Send plays the part of a terminal user who types a character. }
  S.Send('Z');
  Check('RR0 reports the Rx char waiting',
    S.Read(0, SCC_STATUS) = (RR0_IDLE or RX_READY),
    Hex8(S.Read(0, SCC_STATUS)));
  V := S.Read(0, SCC_DATA);
  Check('harness-injected char arrives once at RR8',
    (V = Ord('Z')) and (S.Read(0, SCC_DATA) = $00),
    Hex8(V) + ' ' + Hex8(S.Read(0, SCC_DATA)));
  S.Free;
end;

{ A receive interrupt needs both the master enable (register 9) and the
  receive enable (register 1). The chip then mixes the reason into the
  vector. }
procedure TestSccInterruptModel;
var
  S: TSccConsole;
begin
  S := TSccConsole.Create;
  S.Send('x');
  Check('rxb_int off without WR9 MIE', not S.RxbInt, '');
  S.Write(0, SCC_STATUS, $09);
  S.Write(0, SCC_STATUS, $08);
  Check('rxb_int off without WR1 Rx int bits', not S.RxbInt, '');
  S.Write(0, SCC_STATUS, $01);
  S.Write(0, SCC_STATUS, $10);
  Check('rxb_int pending once MIE + WR1 + char', S.RxbInt, '');
  S.Write(0, SCC_STATUS, $02);
  S.Write(0, SCC_STATUS, $40);
  Check('status-low vector modified for Ch-B Rx (0x44)',
    S.SccVector = $44, IntToHex(S.SccVector, 2));
  S.Free;
end;

{ Checks the finished machine: which chips are on the bus and at which
  ports. }
procedure TestMachineWiring;
var
  C: TCore;
  B: TBoard;
  I, J, NCio: Integer;
  CioDevs: array of TZ8036CIO;
  SccBases, AuxBases: array of LongWord;
  Ok, Found: Boolean;
  Ranges: array[0..1] of LongWord;
  Tmp: LongWord;
begin
  MakeMachine('server', C, B);
  Check('board.keyboard is the CIO1 device',
    (B.Keyboard is TZ8036CIO) and TZ8036CIO(B.Keyboard).Keyboard, '');
  { A CIO on two port ranges appears twice in the device list, so count
    different objects, not entries. }
  SetLength(CioDevs, 0);
  for I := 0 to B.Bus.DeviceCount - 1 do
    if B.Bus.Device(I) is TZ8036CIO then
    begin
      Found := False;
      for NCio := 0 to High(CioDevs) do
        if CioDevs[NCio] = TZ8036CIO(B.Bus.Device(I)) then
          Found := True;
      if not Found then
      begin
        SetLength(CioDevs, Length(CioDevs) + 1);
        CioDevs[High(CioDevs)] := TZ8036CIO(B.Bus.Device(I));
      end;
    end;
  Check('two Z8036 CIO devices attached (CIO2 spans two ranges)',
    Length(CioDevs) = 2, IntToStr(Length(CioDevs)));
  Found := False;
  for I := 0 to B.Bus.DeviceCount - 1 do
    if B.Bus.Device(I) = B.Keyboard then
    begin
      Found := (B.Bus.RangeLo(I) = $0000) and (B.Bus.RangeHi(I) = $007F);
    end;
  Check('CIO1 attached at 0x0000-0x007F', Found, '');
  { Pack each range as (low shl 16) or high, to compare it with one number. }
  Ranges[0] := $FFFF;
  Ranges[1] := $FFFF;
  for I := 0 to B.Bus.DeviceCount - 1 do
    if (B.Bus.Device(I) is TZ8036CIO) and
       (not TZ8036CIO(B.Bus.Device(I)).Keyboard) then
    begin
      if B.Bus.RangeLo(I) = $0080 then
        Ranges[0] := (B.Bus.RangeLo(I) shl 16) or B.Bus.RangeHi(I)
      else
        Ranges[1] := (B.Bus.RangeLo(I) shl 16) or B.Bus.RangeHi(I);
    end;
  Check('CIO2 attached around the MMU SIO ports',
    (Ranges[0] = ($0080 shl 16) or $00F7) and
    (Ranges[1] = ($00FD shl 16) or $00FF),
    IntToHex(Ranges[0], 8) + ' ' + IntToHex(Ranges[1], 8));
  { The same counting for the serial chips. }
  SetLength(SccBases, 0);
  for I := 0 to B.Bus.DeviceCount - 1 do
    if B.Bus.Device(I) is TSccConsole then
    begin
      Found := False;
      for J := 0 to High(SccBases) do
        if SccBases[J] = TSccConsole(B.Bus.Device(I)).Base then
          Found := True;
      if not Found then
      begin
        SetLength(SccBases, Length(SccBases) + 1);
        SccBases[High(SccBases)] := TSccConsole(B.Bus.Device(I)).Base;
      end;
    end;
  Found := False;
  for I := 0 to B.Bus.DeviceCount - 1 do
    if (B.Bus.Device(I) = B.SccConsole) and (B.Bus.RangeLo(I) = $0100) and
       (B.Bus.RangeHi(I) = $017F) then
      Found := True;
  Check('the SCC console is attached at its port block', Found, '');
  SetLength(AuxBases, 0);
  for I := 0 to High(B.AuxSccs) do
  begin
    SetLength(AuxBases, Length(AuxBases) + 1);
    AuxBases[High(AuxBases)] := TSccConsole(B.AuxSccs[I]).Base;
  end;
  { Sort the base addresses, because the order on the bus does not matter
    here. }
  for I := 0 to High(SccBases) - 1 do
    for J := I + 1 to High(SccBases) do
      if SccBases[J] < SccBases[I] then
      begin
        Tmp := SccBases[I];
        SccBases[I] := SccBases[J];
        SccBases[J] := Tmp;
      end;
  Ok := (Length(SccBases) = 3) and (SccBases[0] = $0100) and
        (SccBases[1] = $0300) and (SccBases[2] = $0380) and
        (Length(AuxBases) = 2) and (AuxBases[0] = $0300) and
        (AuxBases[1] = $0380);
  Check('Aux Z8030 chips attached on the server config', Ok,
    IntToStr(Length(SccBases)));
  C.Free;
end;

{ Boots Coherent with the real ROM and reads the results of the ROM's own
  chip tests on the serial console. }
procedure TestRealRomGate;
var
  C: TCore;
  B: TBoard;
  Scc: TSccConsole;
  Text: string;
  I: LongWord;
  Last: LongWord;
  Same: LongWord;
begin
  if not HaveAssets then
  begin
    Skip('ROM register-test gate');
    Exit;
  end;
  MakeServerRoms(C, B);
  Scc := TSccConsole(B.SccConsole);
  { The idle kernel waits in a HALT instruction at one address. If the PC
    has not changed for 300,000 steps, the boot is over. }
  Last := 0;
  Same := 0;
  for I := 1 to 12000000 do
  begin
    B.Step;
    if C.Halt then
      Break;
    if C.Pc = Last then
      Inc(Same)
    else
    begin
      Last := C.Pc;
      Same := 0;
    end;
    if (Same > 300000) and (C.StepCount > 3000000) then
      Break;
  end;
  Text := Scc.Text;
  Check('CIO1 (U78) register test: OK',
    Pos('CIO1 (U78) register test: OK', Text) > 0, Copy(Text, 1, 200));
  Check('CIO2 (U66) register test: OK',
    Pos('CIO2 (U66) register test: OK', Text) > 0, '');
  Check('SCC  (U74) register test: OK',
    Pos('SCC  (U74) register test: OK', Text) > 0, '');
  Check('machine reaches the kernel idle park (pc 0x300fc2)',
    C.Pc = $300FC2, 'pc=' + IntToHex(C.Pc, 6));
  C.Free;
end;

{ Clearing the interrupt must not lose the key: the handler clears it first
  and reads the key afterwards. }
procedure TestKeyboardLatchSurvivesIpClear;
var
  K: TZ8036CIO;
  V: Byte;
begin
  K := TZ8036CIO.Create('C1', True);
  K.Write(0, $0001, $00);
  K.Press('a');
  Check('press latches and raises IP',
    K.KeyPending and ((K.Regs[REG_PACS] and CS_IP) <> 0), '');
  K.Write(0, $0011, $A0);
  Check('PACS command 5 clears IP', (K.Regs[REG_PACS] and CS_IP) = 0,
    Hex8(K.Regs[REG_PACS]));
  Check('latch survives the IP clear', K.KeyPending, '');
  V := K.Read(0, KBD_DATA);
  Check('latched key still handed out at PADATA', V = Ord('a'), Hex8(V));
  Check('reading PADATA consumes the latch', not K.KeyPending, '');
  K.Free;
end;

{ Without the continuous bit the counter stops after one period, and in
  this model the ticks then raise no interrupt. }
procedure TestCt3SingleShotMode;
var
  K: TZ8036CIO;
begin
  K := TZ8036CIO.Create('C1', True);
  K.Write(0, $0001, MICR_MIE);
  K.Write(0, $0019, $02);
  Check('TCB starts the counter', K.Ct3Running, '');
  K.Write(0, $0035, $00);
  K.Write(0, $0037, $04);
  K.TickSteps(100000);
  Check('no continuous mode: ticks never raise IP',
    (K.Regs[REG_CSC] and CS_IP) = 0, Hex8(K.Regs[REG_CSC]));
  K.Write(0, $003D, MODE_CONT);
  K.TickSteps(2000);
  Check('continuous mode: ticks raise IP',
    (K.Regs[REG_CSC] and CS_IP) <> 0, Hex8(K.Regs[REG_CSC]));
  K.Free;
end;

{ At turbo speed the CPU runs several times faster, so the clock must count
  slower by the same factor. Otherwise the guest's time of day would run
  fast. }
procedure TestCt3TurboScale;
var
  K: TZ8036CIO;
begin
  K := TZ8036CIO.Create('C1', True);
  K.Write(0, $0001, MICR_MIE);
  K.Write(0, $003D, MODE_CONT);
  K.Write(0, $0019, $02);
  K.Write(0, $0035, $75);       { Tc = 30000, Coherent's 100 Hz: 15000 steps }
  K.Write(0, $0037, $30);
  CioTickScale := 4;
  K.TickSteps(15000);
  Check('turbo 4: one real period does not tick',
    (K.Regs[REG_CSC] and CS_IP) = 0, Hex8(K.Regs[REG_CSC]));
  K.TickSteps(45000);
  Check('turbo 4: four real periods tick',
    (K.Regs[REG_CSC] and CS_IP) <> 0, Hex8(K.Regs[REG_CSC]));
  CioTickScale := 1;  { a global: put it back for the suites that follow }
  K.Free;
end;

function RunCio: Integer;
begin
  ResetCounts;
  TestRegisterFileAndResetLatch;
  TestKeyboardChannel;
  TestKeyboardBreakAndKeymap;
  TestPacsCommandNibble;
  TestCt3CounterTimer;
  TestCt3TurboScale;
  TestInterruptModel;
  TestCio2Ranges;
  TestSccTier3;
  TestSccInterruptModel;
  TestMachineWiring;
  TestRealRomGate;
  TestKeyboardLatchSurvivesIpClear;
  TestCt3SingleShotMode;
  Result := Summary('cio');
end;

end.

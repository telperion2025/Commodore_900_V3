{$mode objfpc}{$H+}{$B+}
unit test_aux_scc;

{ Aux Z8030 SCC suite (ports tests/test_aux_scc.py): the same-register-
  law Aux chips at configurable block bases, the per-config attach law
  (blocks containing the MMU SIO port-lows attached AROUND them), bus
  routing, VI chain polling every SCC in attach order, WR0 pointer and
  status-vector encoding edges. 42 checks + 2 ROM-gated skips
  fresh-clone (66 with assets).
}

interface

function RunAuxScc: Integer;

implementation

uses
  SysUtils, C900P.Cpu.K, C900P.Cpu, C900P.Bus, C900P.Board, C900P.Mmu,
  C900P.Scc, C900P.Cio, C900P.Machine, C900P.Video.Lores, z8001_kit;

{ An auxiliary chip behaves like the console chip, only at another base
  address. Here the base is 0300, and every port is given as a full
  address: base + channel (20 for A) + register * 2 + 1. }
procedure TestRegisterLaw;
var
  Aux: TSccConsole;
  Raised: Boolean;
  V: Byte;
begin
  Raised := False;
  try
    Aux := TSccConsole.Create($0301);
    Aux.Free;
  except
    on E: EMachineError do Raised := True;
  end;
  Check('misaligned base rejected', Raised, '');
  Aux := TSccConsole.Create($0300);
  Aux.Write(2, $0309, $4C);
  Check('chB WR4 write lands (port 0x0309)', Aux.Ch[CH_B].Wr[4] = $4C,
    Hex8(Aux.Ch[CH_B].Wr[4]));
  Aux.Write(2, $0329, $5A);
  Check('chA WR4 write lands (port 0x0329)', Aux.Ch[CH_A].Wr[4] = $5A,
    Hex8(Aux.Ch[CH_A].Wr[4]));
  Check('channels are independent',
    (Aux.Ch[CH_B].Wr[4] = $4C) and (Aux.Ch[CH_A].Wr[4] = $5A), '');
  Check('WR4 reads back through the port', Aux.Read(2, $0309) = $4C,
    Hex8(Aux.Read(2, $0309)));
  Check('outside the block reads 0 (Aux2 block)', Aux.Read(2, $0389) = $00,
    Hex8(Aux.Read(2, $0389)));
  { Register 2 (vector) and register 9 (master control) exist only once in
    the chip, so a write through one channel shows up in both. }
  Aux.Write(2, $0305, $20);
  Check('WR2 mirrors to channel A', Aux.Ch[CH_A].Wr[2] = $20,
    Hex8(Aux.Ch[CH_A].Wr[2]));
  Aux.Write(2, $0313, $C1);
  Check('WR9 mirrors to channel A', Aux.Ch[CH_A].Wr[9] = $C1,
    Hex8(Aux.Ch[CH_A].Wr[9]));
  Aux.Send('x');
  Check('RR0 shows a waiting char (0x0301)', (Aux.Read(2, $0301) and $01) <> 0,
    Hex8(Aux.Read(2, $0301)));
  V := Aux.Read(2, $0311);
  Check('RR8 returns the char (0x0311)', V = Ord('x'), Hex8(V));
  Check('RR8 read consumed the char', (Aux.Read(2, $0301) and $01) = 0, '');
  Aux.Send('y');
  Check('no ChB Rx interrupt with WR9 MIE clear', not Aux.RxbInt, '');
  Aux.Free;
end;

{ How many auxiliary chips each machine type has, and where. }
procedure TestMachineWiring;
const
  Cfg: array[0..2] of string = ('server', 'hires', 'lores');
  ExpN: array[0..2] of Integer = (2, 2, 4);
  ExpLo: array[0..3] of LongWord = ($0300, $0380, $0600, $0680);
var
  C: TCore;
  B: TBoard;
  I, J, K: Integer;
  Ok: Boolean;
  Raised: Boolean;
  ErrMsg: string;
begin
  for K := 0 to 2 do
  begin
    MakeMachine(Cfg[K], C, B);
    Ok := Length(B.AuxSccs) = ExpN[K];
    if Ok then
      for I := 0 to ExpN[K] - 1 do
        if TSccConsole(B.AuxSccs[I]).Base <> ExpLo[I] then
          Ok := False;
    Check(Cfg[K] + ' config attaches the expected Aux chips', Ok,
      IntToStr(Length(B.AuxSccs)));
    C.Free;
  end;
  MakeMachine('server', C, B);
  C.IoWriteB(2, $0309, $4C);
  Check('bus write at 0x0309 lands in Aux1 WR4',
    TSccConsole(B.AuxSccs[0]).Ch[CH_B].Wr[4] = $4C,
    Hex8(TSccConsole(B.AuxSccs[0]).Ch[CH_B].Wr[4]));
  C.IoWriteB(2, $0109, $77);
  Check('main SCC block unchanged by the Aux write',
    (TSccConsole(B.SccConsole).Ch[CH_B].Wr[4] = $77) and
    (TSccConsole(B.AuxSccs[0]).Ch[CH_B].Wr[4] = $4C), '');
  { Port 03FC lies inside the block of Aux 1, but its low byte FC belongs
    to the MMU. The MMU must win. }
  Raised := False;
  try
    C.IoWriteB(1, $03FC, $00);
  except
    on E: EMmuCommandError do Raised := True;
  end;
  Check('0x03FC routes to the MMU (raises)', Raised, '');
  Raised := False;
  ErrMsg := '';
  try
    C.IoWriteB(2, $03FC, $00);
  except
    on E: EMachineError do
    begin
      Raised := True;
      ErrMsg := E.Message;
    end;
  end;
  Check('standard I/O to 0x03FC raises (MMU claim)',
    Raised and (Pos('Special I/O', ErrMsg) > 0), ErrMsg);
  Check('Aux2 untouched by the 0x03FC write',
    TSccConsole(B.AuxSccs[1]).Ch[CH_B].Wr[4] = $00, '');
  C.Free;
end;

{ When several chips want an interrupt, the one attached first wins, like
  the daisy chain on the board. }
procedure TestViChain;
var
  C: TCore;
  B: TBoard;
  MainScc, Aux1: TSccConsole;
begin
  MakeMachine('hires', C, B);
  MainScc := TSccConsole(B.SccConsole);
  Aux1 := TSccConsole(B.AuxSccs[0]);
  { Give both chips the same situation: receive interrupt enabled, one
    character waiting, but different vectors (08 and 30). }
  MainScc.Ch[CH_B].Wr[1] := $08;
  MainScc.Ch[CH_B].Wr[2] := $08;
  MainScc.Ch[CH_B].Wr[9] := $08;
  MainScc.Ch[CH_B].RxAvail := True;
  MainScc.Ch[CH_B].RxData := $41;
  Aux1.Ch[CH_B].Wr[1] := $08;
  Aux1.Ch[CH_B].Wr[2] := $30;
  Aux1.Ch[CH_B].Wr[9] := $08;
  Aux1.Ch[CH_B].RxAvail := True;
  Aux1.Ch[CH_B].RxData := $41;
  B.Step;
  Check('main console SCC wins the VI (attach order)', C.ViVector = $04,
    IntToHex(C.ViVector, 2));
  MainScc.Ch[CH_B].RxAvail := False;
  B.Step;
  Check('aux chip delivers its VI vector when main is idle',
    C.ViVector = $34, IntToHex(C.ViVector, 2));
  Aux1.Ch[CH_B].Wr[9] := $00;
  B.Step;
  Check('no SCC VI with WR9 MIE clear', not C.ViLine, '');
  C.Free;
end;

{ Turns the collected console bytes into a string. }
function ConsoleStr(const Console: array of Byte): string;
var
  J: Integer;
begin
  SetLength(Result, Length(Console));
  for J := 0 to High(Console) do
    Result[J + 1] := Chr(Console[J]);
end;

{ Boots Coherent and checks that its driver programmed both extra chips
  with exactly the values found in the kernel's table. }
procedure TestAuxBootGate;
const
  { Registers and values that the kernel writes to every channel. }
  BodyReg: array[0..8] of Integer = (3, 4, 5, 10, 11, 12, 13, 14, 15);
  BodyVal: array[0..8] of Byte = ($C1, $4C, $68, $00, $56, $11, $00, $03, $00);
var
  C: TCore;
  B: TBoard;
  Console: array of Byte;
  I, N, Last, Same: LongWord;
  Text: string;
  Chip, Chan, R: Integer;
  Vec: Byte;
  Aux: TSccConsole;
  Ok, NoRx: Boolean;
begin
  if not HaveAssets then
  begin
    Skip('Aux boot gate (server config)');
    Exit;
  end;
  MakeMachine('server', C, B, ImageHiRes, ImageHiRes, RomLoPath, RomHiPath,
    1024);
  SetLength(Console, 0);
  Last := 0;
  Same := 0;
  for I := 1 to 17000000 do
  begin
    { Catch each character that a program writes with the write() system
      call; the hi-res console never sends it to the serial port. }
    if TapWrite4(C) then
    begin
      SetLength(Console, Length(Console) + 1);
      Console[High(Console)] := C.Rw(12) and $FF;
    end;
    B.Step;
    if C.Pc = Last then
      Inc(Same)
    else
    begin
      Last := C.Pc;
      Same := 0;
    end;
    if (Same > 300000) and (C.StepCount > 3000000) then  { the idle kernel sits in HALT }
      Break;
  end;
  Check('server config boots Coherent to the idle park',
    C.Pc = $300FC2, 'pc=' + IntToHex(C.Pc, 6));
  Text := ConsoleStr(Console);
  Check('init''s kv failure prints on the server console too',
    Pos('load: kv: device busy', Text) > 0, Copy(Text, Length(Text) - 79, 80));
  Check('server single-user shell prompt "# "',
    (Length(Text) >= 2) and (Copy(Text, Length(Text) - 1, 2) = '# '),
    Copy(Text, Length(Text) - 79, 80));
  for Chip := 0 to 1 do
  begin
    Aux := TSccConsole(B.AuxSccs[Chip]);
    if Chip = 0 then
      Vec := $20
    else
      Vec := $30;
    for Chan := CH_B to CH_A do
    begin
      Ok := True;
      for R := 0 to 8 do
        if Aux.Ch[Chan].Wr[BodyReg[R]] <> BodyVal[R] then
          Ok := False;
      if Chan = CH_B then
        Check('census init body lands verbatim (Aux' + IntToStr(Chip + 1) +
          ' chB)', Ok, '')
      else
        Check('census init body lands verbatim (Aux' + IntToStr(Chip + 1) +
          ' chA)', Ok, '');
    end;
    Check('vector WR2 = 0x' + IntToHex(Vec, 2) + ' (Aux' +
      IntToStr(Chip + 1) + ')',
      (Aux.Ch[CH_B].Wr[2] = Vec) and (Aux.Ch[CH_A].Wr[2] = Vec),
      Hex8(Aux.Ch[CH_B].Wr[2]));
    Check('WR9 = 0xc1 reset (Aux' + IntToStr(Chip + 1) + ')',
      Aux.Ch[CH_B].Wr[9] = $C1, Hex8(Aux.Ch[CH_B].Wr[9]));
  end;
  NoRx := True;
  for Chip := 0 to High(B.AuxSccs) do
  begin
    Aux := TSccConsole(B.AuxSccs[Chip]);
    for Chan := CH_B to CH_A do
      if Aux.Ch[Chan].RxAvail then
        NoRx := False;
  end;
  Check('no Rx character ever arrives (census: zero reads)', NoRx, '');
  C.Free;
end;

{ Counts login prompts, so a test can tell a new one from an old one. }
function CountLogins(const S: string): Integer;
var
  P: Integer;
begin
  Result := 0;
  P := Pos('Coherent login: ', S);
  while P > 0 do
  begin
    Inc(Result);
    P := Pos('Coherent login: ', S, P + 1);
  end;
end;

{ Type S on the serial line, one character per Rx interrupt. }
procedure SendLine(B: TBoard; Scc: TSccConsole; const S: string);
var
  Ch: Char;
  N: LongWord;
begin
  for Ch in S do
  begin
    Scc.Send(Ch);
    N := 0;
    while Scc.Ch[CH_B].RxAvail and (N < 2000000) do
    begin
      Inc(N);
      B.Step;
    end;
  end;
end;

{ Step until the output past Mark ends with Tail (checked every 1000
  steps). }
function RunUntilTail(B: TBoard; Scc: TSccConsole; Mark: Integer;
  const Tail: string; Cap: LongWord): Boolean;
var
  I: LongWord;
  T: string;
begin
  Result := False;
  for I := 1 to Cap do
  begin
    B.Step;
    if (I mod 1000) = 0 then
    begin
      T := Scc.Text;
      if Length(T) >= Mark + Length(Tail) then
        if Copy(T, Length(T) - Length(Tail) + 1, Length(Tail)) = Tail then
          Exit(True);
    end;
  end;
end;

{ The longest check here: a user on a serial terminal logs in, runs exit
  and logs out with Ctrl-D. }
procedure TestTerminalLoginGate;
var
  C: TCore;
  B: TBoard;
  Scc: TSccConsole;
  I: Integer;
  N, Last, Same: LongWord;
  Prompt, Consumed, Logged: Boolean;
  Text, Banner: string;
  Logins, Mark: Integer;
  Ch: Char;
  Aux: TSccConsole;
begin
  if not (HaveRoms and FileExists(ImageLoRes)) then
  begin
    Skip('terminal login gate (lores multi-user boot)');
    Exit;
  end;
  MakeMachine('lores', C, B, ImageLoRes, ImageLoRes, RomLoPath, RomHiPath,
    1024);
  Scc := TSccConsole(B.SccConsole);
  Prompt := False;
  Last := 0;
  Same := 0;
  for I := 1 to 13000000 do
  begin
    B.Step;
    if C.Pc = Last then
      Inc(Same)
    else
    begin
      Last := C.Pc;
      Same := 0;
    end;
    if (Same > 300000) and (C.StepCount > 4000000) then
      Break;
  end;
  { The SCC transcript only grows, so the prompt is checked once after
    the boot loop. (Polling it only past StepCount 6M tied the check to
    the real ROM's ~7M-step boot: StepCount does not advance in HALT,
    and the synthetic ROM reaches the kernel's multi-user park at ~2.3M,
    so the old guard could never fire there.) }
  Prompt := Pos('Coherent login', Scc.Text) > 0;
  Check('multi-user boot: getty prompt on the serial line', Prompt,
    Copy(Scc.Text, Length(Scc.Text) - 59, 60));
  Text := Scc.Text;
  Banner := #13 + 'Coherent (914K, 10754) Version 0.7.3';
  Check('kernel banner precedes the prompt on the serial line',
    Copy(Text, 1, Length(Banner)) = Banner, Copy(Text, 1, 60));
  Check('getty line Rx interrupts armed (WR1=0x13)',
    Scc.Ch[CH_B].Wr[1] = $13, Hex8(Scc.Ch[CH_B].Wr[1]));
  Check('getty line WR9 MIE set', Scc.Ch[CH_B].Wr[9] = $09,
    Hex8(Scc.Ch[CH_B].Wr[9]));
  Check('getty line WR5=0xea / WR3=0xc1',
    (Scc.Ch[CH_B].Wr[5] = $EA) and (Scc.Ch[CH_B].Wr[3] = $C1), '');
  Check('the video terminal (tty80) shows its own getty prompt',
    (B.Video <> nil) and
    (Pos('Coherent login: ', TLoresConsole(B.Video).ConsoleTextJoined) > 0),
    '');
  for I := 0 to High(B.AuxSccs) do
  begin
    Aux := TSccConsole(B.AuxSccs[I]);
    if (Aux.Base = $0300) or (Aux.Base = $0380) then
    begin
      Check('aux chip untouched by the multi-user boot (WR9=0xc1, no output)',
        (Aux.Ch[CH_B].Wr[9] = $C1) and (Length(Aux.Output) = 0), '');
      Break;
    end;
  end;
  { Type "root" and wait after each character until the driver has read it. }
  Consumed := True;
  for Ch in 'root' + #10 do
  begin
    Scc.Send(Ch);
    N := 0;
    while Scc.Ch[CH_B].RxAvail and (N < 2000000) do
    begin
      Inc(N);
      B.Step;
    end;
    if Scc.Ch[CH_B].RxAvail then
      Consumed := False;
  end;
  Check('injected serial chars consumed via the Rx interrupt', Consumed, '');
  { Wait for the shell prompt of root, a "#". }
  Logged := False;
  for I := 1 to 10000000 do
  begin
    B.Step;
    Text := Scc.Text;
    { nested if: under $B+ the index would be evaluated on an empty
      string too (access violation) }
    if Length(Text) > 0 then
      if Text[Length(Text)] = '#' then
      begin
        Logged := True;
        Break;
      end;
  end;
  Text := Scc.Text;
  Check('''Coherent login: root'' echoed on the serial line',
    Pos('Coherent login: root', Text) > 0, Copy(Text, Length(Text) - 59, 60));
  Check('login -> shell chain: shell prompt on the serial line',
    Logged and (Copy(Text, Length(Text), 1) = '#'),
    Copy(Text, Length(Text) - 39, 40));

  { Logging out. Coherent 0.7.3's interactive sh ignores the exit
    builtin: the manual says exit "does not terminate" an interactive
    shell [S: Coherent 3.1 manual, exit], and the 0.7.3 /bin/sh code for
    longjmp code 8 (RUEXITS) only leaves its command loop when not
    interactive [C: decoded from the Vol1 binary; later MWC sh source
    adds 'rcode == RUEXITS' to that test]. End-of-file (Ctrl-D, the
    tty EOF character) is how a user logs out: getty must print a fresh
    login prompt. }
  Logins := CountLogins(Scc.Text);
  Mark := Length(Scc.Text);
  SendLine(B, Scc, 'exit' + #10);
  Logged := RunUntilTail(B, Scc, Mark, '# ', 6000000);
  Text := Scc.Text;
  Check('0.7.3 interactive sh: exit leaves the shell running (prompt back)',
    Logged and (CountLogins(Text) = Logins),
    Copy(Text, Mark + 1, 60));
  Mark := Length(Scc.Text);
  SendLine(B, Scc, #4);
  Logged := False;
  for I := 1 to 15000000 do
  begin
    B.Step;
    if (I mod 1000) = 0 then
      if CountLogins(Scc.Text) > Logins then
      begin
        Logged := True;
        Break;
      end;
  end;
  Text := Scc.Text;
  Check('Ctrl-D (EOF) logs out: getty prints a fresh login prompt',
    Logged, Copy(Text, Mark + 1, 60));
  C.Free;
end;

{ Register 0 holds a command as well as a pointer. Command 1 adds 8 to the
  register number. }
procedure TestSccPointerCommand;
var
  Aux: TSccConsole;
begin
  Aux := TSccConsole.Create($0300);
  Aux.Write(2, $0300, $08);
  Check('WR0 cmd 1 (point high) latches ptr 8', Aux.Ch[CH_B].Ptr = $08,
    Hex8(Aux.Ch[CH_B].Ptr));
  Aux.Write(2, $0300, $41);
  Check('pointed access lands on WR8 (tx data)', Aux.Text = 'A', Aux.Text);
  Check('pointer consumed after one access', Aux.Ch[CH_B].Ptr = 0,
    Hex8(Aux.Ch[CH_B].Ptr));
  Aux.Free;
end;

{ The chip mixes the interrupt reason into the vector: into bits 3 to 1,
  or, with the status-high bit set, into bits 6 to 4. }
procedure TestSccVectorEncoding;
var
  Aux: TSccConsole;
begin
  Aux := TSccConsole.Create($0300);
  Aux.Ch[CH_B].Wr[2] := $30;
  Aux.Ch[CH_B].Wr[9] := $08;
  Aux.Ch[CH_B].Wr[1] := $18;
  Aux.Send('A');
  Check('rxb_int with MIE + RxIE + pending char', Aux.RxbInt, '');
  Check('vector without VIS: status in low bits', Aux.SccVector = $34,
    Hex8(Aux.SccVector));
  Aux.Ch[CH_B].Wr[9] := $18;
  Check('vector with VIS: status in high bits', Aux.SccVector = $20,
    Hex8(Aux.SccVector));
  Aux.Ch[CH_B].Wr[1] := $00;
  Check('no rxb_int without RxIE', not Aux.RxbInt, '');
  Check('raw vector when not interrupting', Aux.SccVector = $30,
    Hex8(Aux.SccVector));
  Aux.Free;
end;

{ An unknown machine name gives a machine without extra chips and video,
  not an error. }
procedure TestMachineConfigEdges;
var
  C: TCore;
  B: TBoard;
begin
  MakeMachine('bogus', C, B);
  Check('unknown config: no aux SCCs', Length(B.AuxSccs) = 0,
    IntToStr(Length(B.AuxSccs)));
  Check('unknown config: no video card', B.Video = nil, '');
  Check('unknown config: console SCC still present', B.SccConsole <> nil, '');
  C.Free;

  MakeMachine('lores', C, B);
  Check('lores config: 4 aux SCCs', Length(B.AuxSccs) = 4,
    IntToStr(Length(B.AuxSccs)));
  Check('lores config: video attached', B.Video <> nil, '');
  C.Free;

  MakeMachine('hires', C, B);
  Check('hires config: 2 aux SCCs', Length(B.AuxSccs) = 2,
    IntToStr(Length(B.AuxSccs)));
  Check('hires config: video attached', B.Video <> nil, '');
  C.Free;
end;

{ Only channel B is connected to anything that shows output. Also checks
  the last port of the block and the first one after it. }
procedure TestSccChannelEdges;
var
  Aux: TSccConsole;
begin
  Aux := TSccConsole.Create($0300);
  Aux.Write(2, $0330, $41);
  Check('chA WR8 does not emit tx output', Aux.Text = '', Aux.Text);
  Aux.Write(2, $0310, $42);
  Check('chB WR8 emits tx output', Aux.Text = 'B', Aux.Text);
  Aux.Write(2, $037F, $5A);
  Check('top of block (base+0x7F) is in range',
    Aux.Read(2, $037F) = $5A, Hex8(Aux.Read(2, $037F)));
  Check('base+0x80 is outside the block', Aux.Read(2, $0380) = $00,
    Hex8(Aux.Read(2, $0380)));
  Aux.Free;
end;

function RunAuxScc: Integer;
begin
  ResetCounts;
  TestRegisterLaw;
  TestMachineWiring;
  TestViChain;
  TestAuxBootGate;
  TestTerminalLoginGate;
  TestSccPointerCommand;
  TestSccVectorEncoding;
  TestMachineConfigEdges;
  TestSccChannelEdges;
  Result := Summary('aux-scc');
end;

end.

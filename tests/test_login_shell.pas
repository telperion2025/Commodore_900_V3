{$mode objfpc}{$H+}{$B+}
unit test_login_shell;

{ Login/shell suite, the 5c gate (ports tests/test_login_shell.py):
  boots real Coherent Vol 1 (server-class devices, hires config
  attach law) and drives the single-user shell -> getty -> login ->
  shell chain with authentic keyboard scan codes. Console text is
  tapped from user-mode write(4) syscalls (char in Rw(12)). The
  screen-bitmap decode checks run through the hi-res kernel-font
  renderer (M7). Phase 4 (handover item 8) types a shifted, piped line
  and a redirected one through C900P.Keyboard (Shift make/break with the
  release on CIO PCDATA bit 2, Backspace = scan code $0E) and reads the
  results off the screen. Fresh-clone: 0 pass + 1 skip; with ROMs: 17
  checks, identical to the oracle.
}

interface

function RunLoginShell: Integer;

implementation

uses
  SysUtils, Classes, C900P.Cpu.K, C900P.Cpu, C900P.Bus, C900P.Board,
  C900P.Machine, C900P.Cio, C900P.Keyboard, C900P.Video.Hires, z8001_kit;

const
  { Where the kernel idles, and how long the test waits for things, in
    instructions. }
  KERNEL_PARK_PC = $300FC2;
  PARK_STABLE = 300000;  { steps at one address that count as "idle" }
  BOOT_STEPS = 17000000;  { upper limit for the boot }
  SETTLE_STEPS = 100000;  { pause after every key }
  CONSUME_STEPS = 600000;  { longest wait until a key is taken }
  PHASE_STEPS = 6000000;  { pause after a whole command }

  { Keyboard scan codes for "/etc/getty" and "root", each with Return (1C)
    at the end. }
  GettyLine: array[0..10] of Byte =
    ($35, $12, $14, $2E, $35, $22, $12, $14, $14, $15, $1C);
  RootLine: array[0..4] of Byte = ($13, $18, $18, $14, $1C);

{ True when some screen row, stripped of surrounding blanks, equals Want. }
function ScreenHasRow(const Screen, Want: string): Boolean;
var
  L: TStringList;
  I: Integer;
begin
  Result := False;
  L := TStringList.Create;
  try
    L.Text := Screen;
    for I := 0 to L.Count - 1 do
      if Trim(L[I]) = Want then
        Exit(True);
  finally
    L.Free;
  end;
end;

{ One long session on the machine with the bitmap screen: boot, start
  getty, log in, then type two command lines. }
procedure TestLoginShell;
var
  C: TCore;
  B: TBoard;
  Kbd: TZ8036CIO;
  Console: array of Byte;
  Last: LongWord;
  Same: LongWord;
  I, N0: LongWord;
  Text, Screen: string;
  FontBase: LongWord;
  Nonblank, LastNonblank: Integer;

  { Collects the characters that programs print with write(). It must run
    before each step, while the call is still pending. }
  procedure Tap;
  begin
    if TapWrite4(C) then
    begin
      SetLength(Console, Length(Console) + 1);
      Console[High(Console)] := C.Rw(12) and $FF;
    end;
  end;

  { One instruction with the tap. }
  procedure DoStep;
  begin
    Tap;
    B.Step;
  end;

  function ConsoleStr: string;
  var
    J: Integer;
  begin
    SetLength(Result, Length(Console));
    for J := 0 to High(Console) do
      Result[J + 1] := Chr(Console[J]);
  end;

  function Contains(const Sub: string): Boolean;
  begin
    Result := Pos(Sub, ConsoleStr) > 0;
  end;

  function EndsWith(const Sub: string): Boolean;
  var
    S: string;
  begin
    S := ConsoleStr;
    Result := (Length(S) >= Length(Sub)) and
      (Copy(S, Length(S) - Length(Sub) + 1, Length(Sub)) = Sub);
  end;

  { Looks for a text anywhere in RAM; returns FFFFFFFF when it is not
    there. }
  function RamFind(const Sub: string): LongWord;
  var
    J, K, M: LongWord;
    Ok: Boolean;
  begin
    Result := $FFFFFFFF;
    M := Length(Sub);
    if M = 0 then
      Exit;
    for J := 0 to MEM_SIZE - M do
    begin
      Ok := True;
      for K := 1 to M do
        if C.Mem^[J + K - 1] <> Ord(Sub[K]) then
        begin
          Ok := False;
          Break;
        end;
      if Ok then
      begin
        Result := J;
        Exit;
      end;
    end;
  end;

  { Types raw scan codes: press, wait until the interrupt handler has taken
    the key, then pause. }
  procedure TypeCodes(const Codes: array of Byte);
  var
    CI: Integer;
    J: LongWord;
  begin
    for CI := 0 to High(Codes) do
    begin
      Kbd.Press(Chr(Codes[CI]));
      for J := 1 to CONSUME_STEPS do
      begin
        DoStep;
        if not Kbd.KeyPending then
          Break;
      end;
      for J := 1 to SETTLE_STEPS do
        DoStep;
    end;
  end;

  { key events (make = Press, break = Release), same consume + settle
    pacing as TypeCodes }
  procedure TypeText(const S: string);
  var
    Ev: TKeyEvents;
    EI: Integer;
    J: LongWord;
  begin
    Ev := TextEvents(S);
    for EI := 0 to High(Ev) do
    begin
      SendEvent(Kbd, Ev[EI]);
      for J := 1 to CONSUME_STEPS do
      begin
        DoStep;
        if not Kbd.KeyPending then
          Break;
      end;
      for J := 1 to SETTLE_STEPS do
        DoStep;
    end;
  end;

  { Line N (from 0) of a text with line feeds. }
  function ScreenLine(const S: string; N: Integer): string;
  var
    I, Cur, Start, Len: Integer;
  begin
    Cur := -1;
    Start := 1;
    Len := 0;
    for I := 1 to Length(S) + 1 do
    begin
      if (I > Length(S)) or (S[I] = #10) then
      begin
        Inc(Cur);
        if Cur = N then
          Exit(Copy(S, Start, Len));
        Start := I + 1;
        Len := 0;
      end
      else
        Inc(Len);
    end;
    Result := '';
  end;

  { Text without its leading blanks. }
  function LStrip(const S: string): string;
  var
    I: Integer;
  begin
    I := 1;
    while (I <= Length(S)) and (S[I] = ' ') do
      Inc(I);
    Result := Copy(S, I, Length(S));
  end;

begin
  if not HaveAssets then
  begin
    Skip('login/shell gate');
    Exit;
  end;
  { Boot until the PC has stayed at one address for PARK_STABLE steps. }
  MakeMachine('hires', C, B, ImageHiRes, ImageHiRes, RomLoPath, RomHiPath,
    1024);
  Kbd := TZ8036CIO(B.Keyboard);
  SetLength(Console, 0);
  Last := 0;
  Same := 0;
  for I := 1 to BOOT_STEPS do
  begin
    DoStep;
    if C.Pc = Last then
      Inc(Same)
    else
    begin
      Last := C.Pc;
      Same := 0;
    end;
    if (Same > PARK_STABLE) and (C.StepCount > 3000000) then
      Break;
  end;
  Check('kernel parks in the idle HALT (pc 0x300fc2)',
    C.Pc = KERNEL_PARK_PC, 'pc=' + IntToHex(C.Pc, 6));
  Check('init''s kv load failure prints ''load: kv: device busy''',
    Contains('load: kv: device busy'), Copy(ConsoleStr, Length(ConsoleStr) - 79, 80));
  Check('single-user root shell prompt "# "', EndsWith('# '),
    Copy(ConsoleStr, Length(ConsoleStr) - 79, 80));
  { The kernel draws its own letters into the bitmap. To read the screen,
    the renderer first needs the kernel's font, which it finds in RAM. }
  FontBase := THiResConsole(B.Video).LoadKernelFont(C.Mem, $A3AE6);
  Check('kernel font table located in RAM by signature scan',
    FontBase <> $FFFFFFFF, 'font table not found in RAM');
  Screen := THiResConsole(B.Video).KernelText;
  Nonblank := 0;
  LastNonblank := -1;
  for I := 0 to 31 do
    if LStrip(ScreenLine(Screen, I)) <> '' then
    begin
      Inc(Nonblank);
      LastNonblank := I;
    end;
  Check('the decoded SCREEN shows the ''# '' shell prompt (only the last console row non-blank)',
    (Nonblank = 1) and (LastNonblank = 31) and
    (Copy(LStrip(ScreenLine(Screen, 31)), 1, 1) = '#'),
    IntToStr(Nonblank) + ' rows');

  { Phase 2: start getty by hand, as in single-user mode. }
  N0 := Length(Console);
  TypeCodes(GettyLine);
  for I := 1 to PHASE_STEPS do
    DoStep;
  Check('getty prints the login prompt (''Coherent login: '' literal resident in RAM)',
    RamFind('Coherent login: ') <> $FFFFFFFF, 'literal not found in physical RAM');
  Text := Copy(ConsoleStr, N0 + 1, Length(Console) - N0);
  Check('shell found and ran /etc/getty (no "Can''t find")',
    Pos('Can''t find', Text) = 0, Text);
  Screen := THiResConsole(B.Video).KernelText;
  Check('''Coherent login: '' decoded from the screen bitmap (kernel font)',
    Pos('Coherent login: ', Screen) > 0, '');
  Check('typed line ''/etc/getty'' echoed on the SCREEN',
    Pos('/etc/getty', Screen) > 0, '');

  { Phase 3: log in as root. }
  N0 := Length(Console);
  TypeCodes(RootLine);
  for I := 1 to PHASE_STEPS do
    DoStep;
  Text := Copy(ConsoleStr, N0 + 1, Length(Console) - N0);
  Check('post-login shell prompt "# " via write(4) syscalls',
    EndsWith('# '), Text);
  Check('login/shell chain ran (no "Can''t find" error)',
    Pos('Can''t find', Text) = 0, Text);
  Screen := THiResConsole(B.Video).KernelText;
  Check('''Coherent login: root'' decoded from the screen bitmap',
    Pos('Coherent login: root', Screen) > 0, '');
  Check('post-login shell prompt ''#'' on the last SCREEN row',
    Copy(LStrip(ScreenLine(Screen, 31)), 1, 1) = '#',
    LStrip(ScreenLine(Screen, 31)));

  { phase 4: Shift, key release, Backspace, | > & }
  TypeText('echo Ab'#8'Cd | cat'#13);
  for I := 1 to PHASE_STEPS do
    DoStep;
  Screen := THiResConsole(B.Video).KernelText;
  Check('shifted line typed: ''# echo ACd | cat'' on the SCREEN (capitals, Shift release, Backspace, |)',
    ScreenHasRow(Screen, '# echo ACd | cat'), Screen);
  Check('pipe output ''ACd'' on its own SCREEN row',
    ScreenHasRow(Screen, 'ACd'), '');
  TypeText('echo Hi>/tmp/kb && cat /tmp/kb'#13);
  for I := 1 to PHASE_STEPS do
    DoStep;
  Screen := THiResConsole(B.Video).KernelText;
  Check('''# echo Hi>/tmp/kb && cat /tmp/kb'' typed on the SCREEN',
    ScreenHasRow(Screen, '# echo Hi>/tmp/kb && cat /tmp/kb'), Screen);
  Check('redirected file read back: ''Hi'' on its own SCREEN row',
    ScreenHasRow(Screen, 'Hi'), '');
  C.Free;
end;

function RunLoginShell: Integer;
begin
  ResetCounts;
  TestLoginShell;
  Result := Summary('login-shell');
end;

end.

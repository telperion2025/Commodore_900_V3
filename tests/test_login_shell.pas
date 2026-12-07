{$mode objfpc}{$H+}{$B+}
unit test_login_shell;

{ Login/shell suite, the 5c gate (ports tests/test_login_shell.py):
  boots real Coherent Vol 1 (server-class devices, hires config
  attach law) and drives the single-user shell -> getty -> login ->
  shell chain with authentic keyboard scan codes. Console text is
  tapped from user-mode write(4) syscalls (char in Rw(12)). The
  screen-bitmap decode checks are M7 (video renderers) and skip until
  then. Fresh-clone: 0 pass + 1 skip; with ROMs: 7 pass + 6 video
  skips (13 checks in the oracle).
}

interface

function RunLoginShell: Integer;

implementation

uses
  SysUtils, C900P.Cpu.K, C900P.Cpu, C900P.Bus, C900P.Board,
  C900P.Machine, C900P.Cio, z8001_kit;

const
  KERNEL_PARK_PC = $300FC2;
  PARK_STABLE = 300000;
  BOOT_STEPS = 17000000;
  SETTLE_STEPS = 100000;
  CONSUME_STEPS = 600000;
  PHASE_STEPS = 6000000;

  GettyLine: array[0..10] of Byte =
    ($35, $12, $14, $2E, $35, $22, $12, $14, $14, $15, $1C);
  RootLine: array[0..4] of Byte = ($13, $18, $18, $14, $1C);

procedure TestLoginShell;
var
  C: TCore;
  B: TBoard;
  Kbd: TZ8036CIO;
  Console: array of Byte;
  Last: LongWord;
  Same: LongWord;
  I, N0: LongWord;
  Text: string;

  procedure Tap;
  begin
    if TapWrite4(C) then
    begin
      SetLength(Console, Length(Console) + 1);
      Console[High(Console)] := C.Rw(12) and $FF;
    end;
  end;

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

begin
  if not HaveAssets then
  begin
    Skip('login/shell gate');
    Exit;
  end;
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
  Skip('kernel font table located (M7 video renderer)');
  Skip('decoded screen shows the shell prompt (M7 video renderer)');

  N0 := Length(Console);
  TypeCodes(GettyLine);
  for I := 1 to PHASE_STEPS do
    DoStep;
  Check('getty prints the login prompt (''Coherent login: '' literal resident in RAM)',
    RamFind('Coherent login: ') <> $FFFFFFFF, 'literal not found in physical RAM');
  Text := Copy(ConsoleStr, N0 + 1, Length(Console) - N0);
  Check('shell found and ran /etc/getty (no "Can''t find")',
    Pos('Can''t find', Text) = 0, Text);
  Skip('''Coherent login: '' decoded from the screen bitmap (M7)');
  Skip('typed line ''/etc/getty'' echoed on the screen (M7)');

  N0 := Length(Console);
  TypeCodes(RootLine);
  for I := 1 to PHASE_STEPS do
    DoStep;
  Text := Copy(ConsoleStr, N0 + 1, Length(Console) - N0);
  Check('post-login shell prompt "# " via write(4) syscalls',
    EndsWith('# '), Text);
  Check('login/shell chain ran (no "Can''t find" error)',
    Pos('Can''t find', Text) = 0, Text);
  Skip('''Coherent login: root'' decoded from the screen bitmap (M7)');
  Skip('post-login shell prompt ''#'' on the last screen row (M7)');
  C.Free;
end;

function RunLoginShell: Integer;
begin
  ResetCounts;
  TestLoginShell;
  Result := Summary('login-shell');
end;

end.

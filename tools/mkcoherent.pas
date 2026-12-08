{$mode objfpc}{$H+}{$B+}
program mkcoherent;

{ Headless Coherent floppy-image factory - Pascal port of the Python
  oracle repo's tools/mkcoherent.py (recipe: C900 Release Notes
  section 4). Boots the real Coherent 0.7.3 with the boot EPROMs,
  logs in as root over the emulated console, swaps the PDMAC floppy
  medium for a blank one mid-session, builds a filesystem with
  Coherent's own /etc/mkfs (/dev/fd1, 2300 blocks, mount at /f0),
  copies a seed file on, unmounts, syncs, and finally FLUSHES the
  in-memory medium back to the image file - the save path the PDMAC
  never had (its writes lived only in RAM).

  usage: mkcoherent OUT [--blocks N] [--src FILE] [--verify]
                     [--verbose] [--rom-lo PATH] [--rom-hi PATH]
                     [--boot PATH]

  House conventions: empirically pinned constants carry [C] tags and
  point at their evidence; the typing protocol and park constants
  come from the proven 5c login suite in the Python oracle (tests/
  test_login_shell.py). The SPACE scan code (0x39) is NOT live-pinned
  (the ktab lives in the uncommitted boot ROM), so every run
  live-verifies the 'ls /etc' console echo before trusting it. }

uses
  SysUtils, Classes, C900P.Cpu.K, C900P.Cpu, C900P.Board, C900P.Machine,
  C900P.Cio, C900P.Scc, C900P.Hdc;

const
  KERNEL_PARK_PC = $300FC2;      { kernel idle HALT (logical) [C] }
  PARK_STABLE    = 300000;       { pc samples unchanged -> parked [C] }
  MIN_BOOT_STEPS = 3000000;      { ignore parks before this [C] }
  BOOT_STEPS     = 17000000;     { generous cap (parks ~7.0M) [C] }
  SETTLE_STEPS   = 100000;       { after key consumption, before next [C] }
  CONSUME_STEPS  = 600000;       { cap waiting for one key to be read [C] }
  PROMPT_TIMEOUT = 8000000;     { cap waiting for a prompt/echo [C] }
  DEFAULT_BLOCKS = 2300;         { C900 720K floppy (Rel. Notes s4) }
  FD_DEVICE   = '/dev/fd1';
  MOUNT_POINT = '/f0';

type
  TSession = class(TObject)
  public
    Cpu: TCore;
    Board: TBoard;
    Con: TSccConsole;
    Kbd: TZ8036CIO;
    Hdc: THardDiskController;
    Verbose: Boolean;
    constructor Create(const ARomLo, ARomHi, ABoot: string;
      AVerbose: Boolean);
    procedure Run(N: LongWord);
    procedure BootToShell;
    procedure TypeLine(const S: string);
    function WaitFor(const Needle, What: string): string;
    function EchoSince(Mark: LongInt): string;
    function TailText(N: LongInt): string;
    procedure InsertDiskette(Blocks: LongInt);
    function CmdLogText(N: LongInt): string;
  end;

procedure Die(const Msg: string);
begin
  WriteLn('mkcoherent: ', Msg);
  Halt(1);
end;

procedure Usage;
begin
  WriteLn('usage: mkcoherent OUT [--blocks N] [--src FILE] [--verify]');
  WriteLn('                   [--verbose] [--rom-lo PATH] [--rom-hi PATH]');
  WriteLn('                   [--boot PATH]');
  Halt(2);
end;

{ C900 keyboard scan codes (kernel ktab, docs/07 s15.7 of the Python
  oracle). Enumerated per key: the qwerty rows are not contiguous in
  ASCII, so case ranges would catch interloper letters. }
function ScanCode(Ch: Char): Integer;
begin
  case Ch of
    '1'..'9': Result := $02 + (Ord(Ch) - Ord('1'));
    '0': Result := $0B;
    '-': Result := $0C;
    '=': Result := $0D;
    'q': Result := $10;
    'w': Result := $11;
    'e': Result := $12;
    'r': Result := $13;
    't': Result := $14;
    'y': Result := $15;
    'u': Result := $16;
    'i': Result := $17;
    'o': Result := $18;
    'p': Result := $19;
    '[': Result := $1A;
    ']': Result := $1B;
    #13: Result := $1C;
    'a': Result := $1E;
    's': Result := $1F;
    'd': Result := $20;
    'f': Result := $21;
    'g': Result := $22;
    'h': Result := $23;
    'j': Result := $24;
    'k': Result := $25;
    'l': Result := $26;
    ';': Result := $27;
    '''': Result := $28;
    '`': Result := $29;
    '\': Result := $2B;
    'z': Result := $2C;
    'x': Result := $2D;
    'c': Result := $2E;
    'v': Result := $2F;
    'b': Result := $30;
    'n': Result := $31;
    'm': Result := $32;
    ',': Result := $33;
    '.': Result := $34;
    '/': Result := $35;
    '*': Result := $36;
    ' ': Result := $39;
  else
    Result := -1;
  end;
end;

function LoadFileBytes(const Path: string): TByteArr;
var
  Fs: TFileStream;
  N: Int64;
begin
  SetLength(Result, 0);
  Fs := TFileStream.Create(Path, fmOpenRead);
  try
    N := Fs.Size;
    SetLength(Result, N);
    if N > 0 then
      Fs.ReadBuffer(Result[0], N);
  finally
    Fs.Free;
  end;
end;

{ ---------------------------------------------------------- TSession }

constructor TSession.Create(const ARomLo, ARomHi, ABoot: string;
  AVerbose: Boolean);
begin
  inherited Create;
  Verbose := AVerbose;
  { hd AND floppy = Vol 1 image: rootdev doctrine (proven by the 5c
    login suite in the Python oracle) }
  MakeMachine('hires', Cpu, Board, ABoot, ABoot, ARomLo, ARomHi, 1024);
  Con := TSccConsole(Board.SccConsole);
  Kbd := TZ8036CIO(Board.Keyboard);
  Hdc := THardDiskController(Board.Hdc);
  if Con = nil then
    Die('SCC console not attached');
  if Kbd = nil then
    Die('keyboard CIO not attached');
  if Hdc = nil then
    Die('PDMAC card not attached');
end;

procedure TSession.Run(N: LongWord);
begin
  Board.Run(N);
end;

procedure TSession.BootToShell;
var
  Total, LastPc: LongWord;
  Same: LongInt;
begin
  Total := 0;
  Same := 0;
  LastPc := 0;
  while Total < BOOT_STEPS do
  begin
    Board.Step;
    Inc(Total);
    if Cpu.Pc = LastPc then
      Inc(Same)
    else
    begin
      LastPc := Cpu.Pc;
      Same := 0;
    end;
    if (Same > PARK_STABLE) and (Total > MIN_BOOT_STEPS) then
    begin
      if Cpu.Pc <> KERNEL_PARK_PC then
        Die('boot parked at the wrong pc ($' + IntToHex(Cpu.Pc, 6) +
          '); console tail: ' + TailText(120));
      if Verbose then
        WriteLn('  kernel parked at $300FC2 after ', Total, ' steps');
      Exit;
    end;
  end;
  Die('boot did not reach the kernel idle park; halt=' +
    IntToStr(Ord(Cpu.Halt)) + ' pc=

procedure TSession.TypeLine(const S: string);
var
  I, Code, N: LongInt;
  Ch: Char;
begin
  { one shell line the way the kernel kb driver takes it; the final
    key is Enter (#13 -> scan 0x1C) }
  for I := 1 to Length(S) + 1 do
  begin
    if I <= Length(S) then
      Ch := S[I]
    else
      Ch := #13;
    Code := ScanCode(Ch);
    if Code < 0 then
      Die('cannot type character #' + IntToStr(Ord(Ch)) +
        ' (no ktab entry; the typed alphabet is lowercase letters, ' +
        'digits and - = [ ] ; '' ` \ , . / * space)');
    Kbd.Press(Char(Code));
    N := 0;
    repeat
      Board.Step;
      Inc(N);
    until (not Kbd.KeyPending) or (N >= CONSUME_STEPS);
    Run(SETTLE_STEPS);
  end;
  if Verbose then
    WriteLn('  typed: ', S);
end;

function TSession.EchoSince(Mark: LongInt): string;
var
  I, N: LongInt;
begin
  N := Length(Con.Output);
  if N <= Mark then
    Exit('');
  SetLength(Result, N - Mark);
  for I := Mark to N - 1 do
    Result[I - Mark + 1] := Chr(Con.Output[I]);
end;

function TSession.TailText(N: LongInt): string;
var
  I, Len, Start: LongInt;
begin
  Len := Length(Con.Output);
  if N > Len then
    N := Len;
  Start := Len - N;
  SetLength(Result, N);
  for I := 0 to N - 1 do
    Result[I + 1] := Chr(Con.Output[Start + I]);
end;

function TSession.WaitFor(const Needle, What: string): string;
var
  Mark, LastLen, Len, N, L, I: LongInt;
  Ok: Boolean;
begin
  Mark := Length(Con.Output);
  L := Length(Needle);
  LastLen := Mark;
  N := 0;
  Ok := False;
  while (N < PROMPT_TIMEOUT) and (not Ok) do
  begin
    Board.Step;
    Inc(N);
    Len := Length(Con.Output);
    if Len <> LastLen then
    begin
      LastLen := Len;
      if Len - Mark >= L then
      begin
        Ok := True;
        for I := 0 to L - 1 do
          if Con.Output[Len - L + I] <> Ord(Needle[I + 1]) then
            Ok := False;
      end;
    end;
  end;
  if not Ok then
    Die('timeout waiting for ' + What + '; console tail: ' +
      TailText(160));
  Result := EchoSince(Mark);
end;

function TSession.CmdLogText(N: LongInt): string;
var
  I, Start: LongInt;
  E: TCmdLogEntry;
begin
  Result := '';
  if Length(Hdc.CommandLog) = 0 then
    Exit('[none]');
  if N > Length(Hdc.CommandLog) then
    N := Length(Hdc.CommandLog);
  Start := Length(Hdc.CommandLog) - N;
  for I := Start to Length(Hdc.CommandLog) - 1 do
  begin
    E := Hdc.CommandLog[I];
    if I > Start then
      Result := Result + ' | ';
    Result := Result + E.Ctrl + ' op=' + IntToHex(E.Opcode, 2) +
      ' lba=' + IntToStr(E.Lba) + ' n=' + IntToStr(E.N) +
      ' dma=
begin
  { the emulator-age equivalent of popping the diskette out
    mid-session: the kernel only touches the drive through PDMAC
    command blocks, so the swap is invisible until the next command }
  SetLength(Hdc.Floppy.Image, Blocks * 512);
  if Blocks > 0 then
    FillChar(Hdc.Floppy.Image[0], Blocks * 512, 0);
  Hdc.Floppy.Sectors := Blocks;
  if Verbose then
    WriteLn('  diskette swapped: ', Blocks, ' blocks');
end;

{ getty -> root login -> '# ' prompt (the proven 5c chain), then a
  live space-code check: the typed 'ls /etc' line must come back in
  the console echo with the space intact. }
procedure LoginRoot(S: TSession);
var
  Echo: string;
begin
  S.TypeLine('/etc/getty');
  S.WaitFor('Coherent login: ', 'the login prompt');
  S.TypeLine('root');
  S.WaitFor('# ', 'the root shell prompt');
  S.TypeLine('ls /etc');
  Echo := S.WaitFor('# ', 'space-check prompt');
  if Pos('ls /etc', Echo) = 0 then
    Die('SPACE SCAN CODE NOT VERIFIED: the typed ls /etc did not ' +
      'echo with a space (' + S.TailText(80) + '). The ktab space ' +
      'entry lives in the uncommitted boot ROM; adjust the space ' +
      'entry in tools/mkcoherent.pas and re-run.');
  if S.Verbose then
    WriteLn('  logged in as root; space scan code verified live');
end;

var
  OutPath, RomLo, RomHi, Boot, Src, A, Echo: string;
  Blocks, I: LongInt;
  Verify, Verbose: Boolean;
  S, V: TSession;
  Img: TByteArr;
  Fs: TFileStream;
  Size: Int64;
begin
  OutPath := '';
  Blocks := DEFAULT_BLOCKS;
  Src := '/etc/motd';
  RomLo := 'assets/roms/EPROM_C_900_boot-L_V_1.0.bin';
  RomHi := 'assets/roms/EPROM_C_900_boot-H_V_1.0.bin';
  Boot := 'assets/Coherent.0.7.3.Vol1.Hi.Res.bin';
  Verify := False;
  Verbose := False;
  I := 1;
  while I <= ParamCount do
  begin
    A := ParamStr(I);
    if (A = '-h') or (A = '--help') then
      Usage;
    if A = '--blocks' then
    begin
      Inc(I);
      Blocks := StrToIntDef(ParamStr(I), 0);
    end
    else if A = '--src' then
    begin
      Inc(I);
      Src := ParamStr(I);
    end
    else if A = '--rom-lo' then
    begin
      Inc(I);
      RomLo := ParamStr(I);
    end
    else if A = '--rom-hi' then
    begin
      Inc(I);
      RomHi := ParamStr(I);
    end
    else if A = '--boot' then
    begin
      Inc(I);
      Boot := ParamStr(I);
    end
    else if A = '--verify' then
      Verify := True
    else if A = '--verbose' then
      Verbose := True
    else if OutPath = '' then
      OutPath := A
    else
      Die('unexpected argument: ' + A);
    Inc(I);
  end;
  if OutPath = '' then
    Usage;
  if (Blocks < 2) or (Blocks > 100000) then
    Die('--blocks out of range (2..100000)');
  if not FileExists(RomLo) then
    Die('boot EPROM (low) not found: ' + RomLo + ' - run ' +
      'tools/fetch_roms.sh first (dumps are untracked by policy)');
  if not FileExists(RomHi) then
    Die('boot EPROM (high) not found: ' + RomHi + ' - run ' +
      'tools/fetch_roms.sh first (dumps are untracked by policy)');
  if not FileExists(Boot) then
    Die('Coherent Vol 1 image not found: ' + Boot);

  WriteLn('[1/3] booting Coherent (root fs on the boot floppy, ' +
    'rootdev doctrine) ...');
  S := TSession.Create(RomLo, RomHi, Boot, Verbose);
  S.BootToShell;
  LoginRoot(S);

  WriteLn('[2/3] swapping in the blank diskette and building the ' +
    'filesystem with Coherent mkfs ...');
  S.InsertDiskette(Blocks);
  S.TypeLine('/etc/mkfs ' + FD_DEVICE + ' ' + IntToStr(Blocks));
  Echo := S.WaitFor('# ', 'mkfs completion prompt');
  if Pos('Can''t find', Echo) > 0 then
    Die('mkfs was not found - aborting');
  S.TypeLine('/etc/mount ' + FD_DEVICE + ' ' + MOUNT_POINT);
  S.WaitFor('# ', 'mount completion prompt');
  { seed the filesystem: one real file copied on by Coherent itself }
  S.TypeLine('cp ' + Src + ' ' + MOUNT_POINT + '/motd');
  S.WaitFor('# ', 'cp completion prompt');
  S.TypeLine('/etc/umount ' + FD_DEVICE);
  S.WaitFor('# ', 'umount completion prompt');
  S.TypeLine('sync');
  S.WaitFor('# ', 'sync completion prompt');

  WriteLn('[3/3] flushing the medium to ', OutPath, ' ...');
  Fs := TFileStream.Create(OutPath, fmCreate);
  try
    if Length(S.Hdc.Floppy.Image) > 0 then
      Fs.WriteBuffer(S.Hdc.Floppy.Image[0], Length(S.Hdc.Floppy.Image));
  finally
    Fs.Free;
  end;
  Size := Length(S.Hdc.Floppy.Image);
  WriteLn('  wrote ', Size, ' bytes (', Size div 512,
    ' blocks) - a Coherent-built filesystem');
  if Size < Int64(Blocks) * 512 div 2 then
    Die('suspiciously small image - the filesystem superblock ' +
      'write may have failed');

  if Verify then
  begin
    WriteLn('[verify] rebooting and mounting the new image ...');
    V := TSession.Create(RomLo, RomHi, Boot, Verbose);
    V.BootToShell;
    LoginRoot(V);
    Img := LoadFileBytes(OutPath);
    SetLength(V.Hdc.Floppy.Image, Length(Img));
    if Length(Img) > 0 then
      Move(Img[0], V.Hdc.Floppy.Image[0], Length(Img));
    V.Hdc.Floppy.Sectors := Length(Img) div 512;
    if Verbose then
      WriteLn('  diskette swapped: fresh image (', Length(Img) div 512,
        ' blocks)');
    V.TypeLine('/etc/mount ' + FD_DEVICE + ' ' + MOUNT_POINT);
    V.WaitFor('# ', 'verify mount prompt');
    V.TypeLine('ls ' + MOUNT_POINT);
    Echo := V.WaitFor('# ', 'ls completion');
    if Pos('motd', Echo) = 0 then
      Die('VERIFY FAILED: the seeded file is not visible on the ' +
        'mounted image');
    V.TypeLine('/etc/umount ' + FD_DEVICE);
    V.WaitFor('# ', 'verify umount prompt');
    WriteLn('  verified: ', MOUNT_POINT, '/motd is present on the ' +
      'mounted image');
  end;
  WriteLn('done: ', OutPath);
end.
 + IntToHex(Cpu.Pc, 6) +
    ' steps=' + IntToStr(Total) + '; console tail: ' + TailText(200) +
    '; last disk commands: ' + CmdLogText(12));
end;

procedure TSession.TypeLine(const S: string);
var
  I, Code, N: LongInt;
  Ch: Char;
begin
  { one shell line the way the kernel kb driver takes it; the final
    key is Enter (#13 -> scan 0x1C) }
  for I := 1 to Length(S) + 1 do
  begin
    if I <= Length(S) then
      Ch := S[I]
    else
      Ch := #13;
    Code := ScanCode(Ch);
    if Code < 0 then
      Die('cannot type character #' + IntToStr(Ord(Ch)) +
        ' (no ktab entry; the typed alphabet is lowercase letters, ' +
        'digits and - = [ ] ; '' ` \ , . / * space)');
    Kbd.Press(Char(Code));
    N := 0;
    repeat
      Board.Step;
      Inc(N);
    until (not Kbd.KeyPending) or (N >= CONSUME_STEPS);
    Run(SETTLE_STEPS);
  end;
  if Verbose then
    WriteLn('  typed: ', S);
end;

function TSession.EchoSince(Mark: LongInt): string;
var
  I, N: LongInt;
begin
  N := Length(Con.Output);
  if N <= Mark then
    Exit('');
  SetLength(Result, N - Mark);
  for I := Mark to N - 1 do
    Result[I - Mark + 1] := Chr(Con.Output[I]);
end;

function TSession.TailText(N: LongInt): string;
var
  I, Len, Start: LongInt;
begin
  Len := Length(Con.Output);
  if N > Len then
    N := Len;
  Start := Len - N;
  SetLength(Result, N);
  for I := 0 to N - 1 do
    Result[I + 1] := Chr(Con.Output[Start + I]);
end;

function TSession.WaitFor(const Needle, What: string): string;
var
  Mark, LastLen, Len, N, L, I: LongInt;
  Ok: Boolean;
begin
  Mark := Length(Con.Output);
  L := Length(Needle);
  LastLen := Mark;
  N := 0;
  Ok := False;
  while (N < PROMPT_TIMEOUT) and (not Ok) do
  begin
    Board.Step;
    Inc(N);
    Len := Length(Con.Output);
    if Len <> LastLen then
    begin
      LastLen := Len;
      if Len - Mark >= L then
      begin
        Ok := True;
        for I := 0 to L - 1 do
          if Con.Output[Len - L + I] <> Ord(Needle[I + 1]) then
            Ok := False;
      end;
    end;
  end;
  if not Ok then
    Die('timeout waiting for ' + What + '; console tail: ' +
      TailText(160));
  Result := EchoSince(Mark);
end;

procedure TSession.InsertDiskette(Blocks: LongInt);
begin
  { the emulator-age equivalent of popping the diskette out
    mid-session: the kernel only touches the drive through PDMAC
    command blocks, so the swap is invisible until the next command }
  SetLength(Hdc.Floppy.Image, Blocks * 512);
  if Blocks > 0 then
    FillChar(Hdc.Floppy.Image[0], Blocks * 512, 0);
  Hdc.Floppy.Sectors := Blocks;
  if Verbose then
    WriteLn('  diskette swapped: ', Blocks, ' blocks');
end;

{ getty -> root login -> '# ' prompt (the proven 5c chain), then a
  live space-code check: the typed 'ls /etc' line must come back in
  the console echo with the space intact. }
procedure LoginRoot(S: TSession);
var
  Echo: string;
begin
  S.TypeLine('/etc/getty');
  S.WaitFor('Coherent login: ', 'the login prompt');
  S.TypeLine('root');
  S.WaitFor('# ', 'the root shell prompt');
  S.TypeLine('ls /etc');
  Echo := S.WaitFor('# ', 'space-check prompt');
  if Pos('ls /etc', Echo) = 0 then
    Die('SPACE SCAN CODE NOT VERIFIED: the typed ls /etc did not ' +
      'echo with a space (' + S.TailText(80) + '). The ktab space ' +
      'entry lives in the uncommitted boot ROM; adjust the space ' +
      'entry in tools/mkcoherent.pas and re-run.');
  if S.Verbose then
    WriteLn('  logged in as root; space scan code verified live');
end;

var
  OutPath, RomLo, RomHi, Boot, Src, A, Echo: string;
  Blocks, I: LongInt;
  Verify, Verbose: Boolean;
  S, V: TSession;
  Img: TByteArr;
  Fs: TFileStream;
  Size: Int64;
begin
  OutPath := '';
  Blocks := DEFAULT_BLOCKS;
  Src := '/etc/motd';
  RomLo := 'assets/roms/EPROM_C_900_boot-L_V_1.0.bin';
  RomHi := 'assets/roms/EPROM_C_900_boot-H_V_1.0.bin';
  Boot := 'assets/Coherent.0.7.3.Vol1.Hi.Res.bin';
  Verify := False;
  Verbose := False;
  I := 1;
  while I <= ParamCount do
  begin
    A := ParamStr(I);
    if (A = '-h') or (A = '--help') then
      Usage;
    if A = '--blocks' then
    begin
      Inc(I);
      Blocks := StrToIntDef(ParamStr(I), 0);
    end
    else if A = '--src' then
    begin
      Inc(I);
      Src := ParamStr(I);
    end
    else if A = '--rom-lo' then
    begin
      Inc(I);
      RomLo := ParamStr(I);
    end
    else if A = '--rom-hi' then
    begin
      Inc(I);
      RomHi := ParamStr(I);
    end
    else if A = '--boot' then
    begin
      Inc(I);
      Boot := ParamStr(I);
    end
    else if A = '--verify' then
      Verify := True
    else if A = '--verbose' then
      Verbose := True
    else if OutPath = '' then
      OutPath := A
    else
      Die('unexpected argument: ' + A);
    Inc(I);
  end;
  if OutPath = '' then
    Usage;
  if (Blocks < 2) or (Blocks > 100000) then
    Die('--blocks out of range (2..100000)');
  if not FileExists(RomLo) then
    Die('boot EPROM (low) not found: ' + RomLo + ' - run ' +
      'tools/fetch_roms.sh first (dumps are untracked by policy)');
  if not FileExists(RomHi) then
    Die('boot EPROM (high) not found: ' + RomHi + ' - run ' +
      'tools/fetch_roms.sh first (dumps are untracked by policy)');
  if not FileExists(Boot) then
    Die('Coherent Vol 1 image not found: ' + Boot);

  WriteLn('[1/3] booting Coherent (root fs on the boot floppy, ' +
    'rootdev doctrine) ...');
  S := TSession.Create(RomLo, RomHi, Boot, Verbose);
  S.BootToShell;
  LoginRoot(S);

  WriteLn('[2/3] swapping in the blank diskette and building the ' +
    'filesystem with Coherent mkfs ...');
  S.InsertDiskette(Blocks);
  S.TypeLine('/etc/mkfs ' + FD_DEVICE + ' ' + IntToStr(Blocks));
  Echo := S.WaitFor('# ', 'mkfs completion prompt');
  if Pos('Can''t find', Echo) > 0 then
    Die('mkfs was not found - aborting');
  S.TypeLine('/etc/mount ' + FD_DEVICE + ' ' + MOUNT_POINT);
  S.WaitFor('# ', 'mount completion prompt');
  { seed the filesystem: one real file copied on by Coherent itself }
  S.TypeLine('cp ' + Src + ' ' + MOUNT_POINT + '/motd');
  S.WaitFor('# ', 'cp completion prompt');
  S.TypeLine('/etc/umount ' + FD_DEVICE);
  S.WaitFor('# ', 'umount completion prompt');
  S.TypeLine('sync');
  S.WaitFor('# ', 'sync completion prompt');

  WriteLn('[3/3] flushing the medium to ', OutPath, ' ...');
  Fs := TFileStream.Create(OutPath, fmCreate);
  try
    if Length(S.Hdc.Floppy.Image) > 0 then
      Fs.WriteBuffer(S.Hdc.Floppy.Image[0], Length(S.Hdc.Floppy.Image));
  finally
    Fs.Free;
  end;
  Size := Length(S.Hdc.Floppy.Image);
  WriteLn('  wrote ', Size, ' bytes (', Size div 512,
    ' blocks) - a Coherent-built filesystem');
  if Size < Int64(Blocks) * 512 div 2 then
    Die('suspiciously small image - the filesystem superblock ' +
      'write may have failed');

  if Verify then
  begin
    WriteLn('[verify] rebooting and mounting the new image ...');
    V := TSession.Create(RomLo, RomHi, Boot, Verbose);
    V.BootToShell;
    LoginRoot(V);
    Img := LoadFileBytes(OutPath);
    SetLength(V.Hdc.Floppy.Image, Length(Img));
    if Length(Img) > 0 then
      Move(Img[0], V.Hdc.Floppy.Image[0], Length(Img));
    V.Hdc.Floppy.Sectors := Length(Img) div 512;
    if Verbose then
      WriteLn('  diskette swapped: fresh image (', Length(Img) div 512,
        ' blocks)');
    V.TypeLine('/etc/mount ' + FD_DEVICE + ' ' + MOUNT_POINT);
    V.WaitFor('# ', 'verify mount prompt');
    V.TypeLine('ls ' + MOUNT_POINT);
    Echo := V.WaitFor('# ', 'ls completion');
    if Pos('motd', Echo) = 0 then
      Die('VERIFY FAILED: the seeded file is not visible on the ' +
        'mounted image');
    V.TypeLine('/etc/umount ' + FD_DEVICE);
    V.WaitFor('# ', 'verify umount prompt');
    WriteLn('  verified: ', MOUNT_POINT, '/motd is present on the ' +
      'mounted image');
  end;
  WriteLn('done: ', OutPath);
end.
 + IntToHex(E.Dma, 6);
  end;
end;

procedure TSession.InsertDiskette(Blocks: LongInt);
begin
  { the emulator-age equivalent of popping the diskette out
    mid-session: the kernel only touches the drive through PDMAC
    command blocks, so the swap is invisible until the next command }
  SetLength(Hdc.Floppy.Image, Blocks * 512);
  if Blocks > 0 then
    FillChar(Hdc.Floppy.Image[0], Blocks * 512, 0);
  Hdc.Floppy.Sectors := Blocks;
  if Verbose then
    WriteLn('  diskette swapped: ', Blocks, ' blocks');
end;

{ getty -> root login -> '# ' prompt (the proven 5c chain), then a
  live space-code check: the typed 'ls /etc' line must come back in
  the console echo with the space intact. }
procedure LoginRoot(S: TSession);
var
  Echo: string;
begin
  S.TypeLine('/etc/getty');
  S.WaitFor('Coherent login: ', 'the login prompt');
  S.TypeLine('root');
  S.WaitFor('# ', 'the root shell prompt');
  S.TypeLine('ls /etc');
  Echo := S.WaitFor('# ', 'space-check prompt');
  if Pos('ls /etc', Echo) = 0 then
    Die('SPACE SCAN CODE NOT VERIFIED: the typed ls /etc did not ' +
      'echo with a space (' + S.TailText(80) + '). The ktab space ' +
      'entry lives in the uncommitted boot ROM; adjust the space ' +
      'entry in tools/mkcoherent.pas and re-run.');
  if S.Verbose then
    WriteLn('  logged in as root; space scan code verified live');
end;

var
  OutPath, RomLo, RomHi, Boot, Src, A, Echo: string;
  Blocks, I: LongInt;
  Verify, Verbose: Boolean;
  S, V: TSession;
  Img: TByteArr;
  Fs: TFileStream;
  Size: Int64;
begin
  OutPath := '';
  Blocks := DEFAULT_BLOCKS;
  Src := '/etc/motd';
  RomLo := 'assets/roms/EPROM_C_900_boot-L_V_1.0.bin';
  RomHi := 'assets/roms/EPROM_C_900_boot-H_V_1.0.bin';
  Boot := 'assets/Coherent.0.7.3.Vol1.Hi.Res.bin';
  Verify := False;
  Verbose := False;
  I := 1;
  while I <= ParamCount do
  begin
    A := ParamStr(I);
    if (A = '-h') or (A = '--help') then
      Usage;
    if A = '--blocks' then
    begin
      Inc(I);
      Blocks := StrToIntDef(ParamStr(I), 0);
    end
    else if A = '--src' then
    begin
      Inc(I);
      Src := ParamStr(I);
    end
    else if A = '--rom-lo' then
    begin
      Inc(I);
      RomLo := ParamStr(I);
    end
    else if A = '--rom-hi' then
    begin
      Inc(I);
      RomHi := ParamStr(I);
    end
    else if A = '--boot' then
    begin
      Inc(I);
      Boot := ParamStr(I);
    end
    else if A = '--verify' then
      Verify := True
    else if A = '--verbose' then
      Verbose := True
    else if OutPath = '' then
      OutPath := A
    else
      Die('unexpected argument: ' + A);
    Inc(I);
  end;
  if OutPath = '' then
    Usage;
  if (Blocks < 2) or (Blocks > 100000) then
    Die('--blocks out of range (2..100000)');
  if not FileExists(RomLo) then
    Die('boot EPROM (low) not found: ' + RomLo + ' - run ' +
      'tools/fetch_roms.sh first (dumps are untracked by policy)');
  if not FileExists(RomHi) then
    Die('boot EPROM (high) not found: ' + RomHi + ' - run ' +
      'tools/fetch_roms.sh first (dumps are untracked by policy)');
  if not FileExists(Boot) then
    Die('Coherent Vol 1 image not found: ' + Boot);

  WriteLn('[1/3] booting Coherent (root fs on the boot floppy, ' +
    'rootdev doctrine) ...');
  S := TSession.Create(RomLo, RomHi, Boot, Verbose);
  S.BootToShell;
  LoginRoot(S);

  WriteLn('[2/3] swapping in the blank diskette and building the ' +
    'filesystem with Coherent mkfs ...');
  S.InsertDiskette(Blocks);
  S.TypeLine('/etc/mkfs ' + FD_DEVICE + ' ' + IntToStr(Blocks));
  Echo := S.WaitFor('# ', 'mkfs completion prompt');
  if Pos('Can''t find', Echo) > 0 then
    Die('mkfs was not found - aborting');
  S.TypeLine('/etc/mount ' + FD_DEVICE + ' ' + MOUNT_POINT);
  S.WaitFor('# ', 'mount completion prompt');
  { seed the filesystem: one real file copied on by Coherent itself }
  S.TypeLine('cp ' + Src + ' ' + MOUNT_POINT + '/motd');
  S.WaitFor('# ', 'cp completion prompt');
  S.TypeLine('/etc/umount ' + FD_DEVICE);
  S.WaitFor('# ', 'umount completion prompt');
  S.TypeLine('sync');
  S.WaitFor('# ', 'sync completion prompt');

  WriteLn('[3/3] flushing the medium to ', OutPath, ' ...');
  Fs := TFileStream.Create(OutPath, fmCreate);
  try
    if Length(S.Hdc.Floppy.Image) > 0 then
      Fs.WriteBuffer(S.Hdc.Floppy.Image[0], Length(S.Hdc.Floppy.Image));
  finally
    Fs.Free;
  end;
  Size := Length(S.Hdc.Floppy.Image);
  WriteLn('  wrote ', Size, ' bytes (', Size div 512,
    ' blocks) - a Coherent-built filesystem');
  if Size < Int64(Blocks) * 512 div 2 then
    Die('suspiciously small image - the filesystem superblock ' +
      'write may have failed');

  if Verify then
  begin
    WriteLn('[verify] rebooting and mounting the new image ...');
    V := TSession.Create(RomLo, RomHi, Boot, Verbose);
    V.BootToShell;
    LoginRoot(V);
    Img := LoadFileBytes(OutPath);
    SetLength(V.Hdc.Floppy.Image, Length(Img));
    if Length(Img) > 0 then
      Move(Img[0], V.Hdc.Floppy.Image[0], Length(Img));
    V.Hdc.Floppy.Sectors := Length(Img) div 512;
    if Verbose then
      WriteLn('  diskette swapped: fresh image (', Length(Img) div 512,
        ' blocks)');
    V.TypeLine('/etc/mount ' + FD_DEVICE + ' ' + MOUNT_POINT);
    V.WaitFor('# ', 'verify mount prompt');
    V.TypeLine('ls ' + MOUNT_POINT);
    Echo := V.WaitFor('# ', 'ls completion');
    if Pos('motd', Echo) = 0 then
      Die('VERIFY FAILED: the seeded file is not visible on the ' +
        'mounted image');
    V.TypeLine('/etc/umount ' + FD_DEVICE);
    V.WaitFor('# ', 'verify umount prompt');
    WriteLn('  verified: ', MOUNT_POINT, '/motd is present on the ' +
      'mounted image');
  end;
  WriteLn('done: ', OutPath);
end.
 + IntToHex(Cpu.Pc, 6) +
    ' steps=' + IntToStr(Total) + '; console tail: ' + TailText(200) +
    '; last disk commands: ' + CmdLogText(12));
end;

procedure TSession.TypeLine(const S: string);
var
  I, Code, N: LongInt;
  Ch: Char;
begin
  { one shell line the way the kernel kb driver takes it; the final
    key is Enter (#13 -> scan 0x1C) }
  for I := 1 to Length(S) + 1 do
  begin
    if I <= Length(S) then
      Ch := S[I]
    else
      Ch := #13;
    Code := ScanCode(Ch);
    if Code < 0 then
      Die('cannot type character #' + IntToStr(Ord(Ch)) +
        ' (no ktab entry; the typed alphabet is lowercase letters, ' +
        'digits and - = [ ] ; '' ` \ , . / * space)');
    Kbd.Press(Char(Code));
    N := 0;
    repeat
      Board.Step;
      Inc(N);
    until (not Kbd.KeyPending) or (N >= CONSUME_STEPS);
    Run(SETTLE_STEPS);
  end;
  if Verbose then
    WriteLn('  typed: ', S);
end;

function TSession.EchoSince(Mark: LongInt): string;
var
  I, N: LongInt;
begin
  N := Length(Con.Output);
  if N <= Mark then
    Exit('');
  SetLength(Result, N - Mark);
  for I := Mark to N - 1 do
    Result[I - Mark + 1] := Chr(Con.Output[I]);
end;

function TSession.TailText(N: LongInt): string;
var
  I, Len, Start: LongInt;
begin
  Len := Length(Con.Output);
  if N > Len then
    N := Len;
  Start := Len - N;
  SetLength(Result, N);
  for I := 0 to N - 1 do
    Result[I + 1] := Chr(Con.Output[Start + I]);
end;

function TSession.WaitFor(const Needle, What: string): string;
var
  Mark, LastLen, Len, N, L, I: LongInt;
  Ok: Boolean;
begin
  Mark := Length(Con.Output);
  L := Length(Needle);
  LastLen := Mark;
  N := 0;
  Ok := False;
  while (N < PROMPT_TIMEOUT) and (not Ok) do
  begin
    Board.Step;
    Inc(N);
    Len := Length(Con.Output);
    if Len <> LastLen then
    begin
      LastLen := Len;
      if Len - Mark >= L then
      begin
        Ok := True;
        for I := 0 to L - 1 do
          if Con.Output[Len - L + I] <> Ord(Needle[I + 1]) then
            Ok := False;
      end;
    end;
  end;
  if not Ok then
    Die('timeout waiting for ' + What + '; console tail: ' +
      TailText(160));
  Result := EchoSince(Mark);
end;

procedure TSession.InsertDiskette(Blocks: LongInt);
begin
  { the emulator-age equivalent of popping the diskette out
    mid-session: the kernel only touches the drive through PDMAC
    command blocks, so the swap is invisible until the next command }
  SetLength(Hdc.Floppy.Image, Blocks * 512);
  if Blocks > 0 then
    FillChar(Hdc.Floppy.Image[0], Blocks * 512, 0);
  Hdc.Floppy.Sectors := Blocks;
  if Verbose then
    WriteLn('  diskette swapped: ', Blocks, ' blocks');
end;

{ getty -> root login -> '# ' prompt (the proven 5c chain), then a
  live space-code check: the typed 'ls /etc' line must come back in
  the console echo with the space intact. }
procedure LoginRoot(S: TSession);
var
  Echo: string;
begin
  S.TypeLine('/etc/getty');
  S.WaitFor('Coherent login: ', 'the login prompt');
  S.TypeLine('root');
  S.WaitFor('# ', 'the root shell prompt');
  S.TypeLine('ls /etc');
  Echo := S.WaitFor('# ', 'space-check prompt');
  if Pos('ls /etc', Echo) = 0 then
    Die('SPACE SCAN CODE NOT VERIFIED: the typed ls /etc did not ' +
      'echo with a space (' + S.TailText(80) + '). The ktab space ' +
      'entry lives in the uncommitted boot ROM; adjust the space ' +
      'entry in tools/mkcoherent.pas and re-run.');
  if S.Verbose then
    WriteLn('  logged in as root; space scan code verified live');
end;

var
  OutPath, RomLo, RomHi, Boot, Src, A, Echo: string;
  Blocks, I: LongInt;
  Verify, Verbose: Boolean;
  S, V: TSession;
  Img: TByteArr;
  Fs: TFileStream;
  Size: Int64;
begin
  OutPath := '';
  Blocks := DEFAULT_BLOCKS;
  Src := '/etc/motd';
  RomLo := 'assets/roms/EPROM_C_900_boot-L_V_1.0.bin';
  RomHi := 'assets/roms/EPROM_C_900_boot-H_V_1.0.bin';
  Boot := 'assets/Coherent.0.7.3.Vol1.Hi.Res.bin';
  Verify := False;
  Verbose := False;
  I := 1;
  while I <= ParamCount do
  begin
    A := ParamStr(I);
    if (A = '-h') or (A = '--help') then
      Usage;
    if A = '--blocks' then
    begin
      Inc(I);
      Blocks := StrToIntDef(ParamStr(I), 0);
    end
    else if A = '--src' then
    begin
      Inc(I);
      Src := ParamStr(I);
    end
    else if A = '--rom-lo' then
    begin
      Inc(I);
      RomLo := ParamStr(I);
    end
    else if A = '--rom-hi' then
    begin
      Inc(I);
      RomHi := ParamStr(I);
    end
    else if A = '--boot' then
    begin
      Inc(I);
      Boot := ParamStr(I);
    end
    else if A = '--verify' then
      Verify := True
    else if A = '--verbose' then
      Verbose := True
    else if OutPath = '' then
      OutPath := A
    else
      Die('unexpected argument: ' + A);
    Inc(I);
  end;
  if OutPath = '' then
    Usage;
  if (Blocks < 2) or (Blocks > 100000) then
    Die('--blocks out of range (2..100000)');
  if not FileExists(RomLo) then
    Die('boot EPROM (low) not found: ' + RomLo + ' - run ' +
      'tools/fetch_roms.sh first (dumps are untracked by policy)');
  if not FileExists(RomHi) then
    Die('boot EPROM (high) not found: ' + RomHi + ' - run ' +
      'tools/fetch_roms.sh first (dumps are untracked by policy)');
  if not FileExists(Boot) then
    Die('Coherent Vol 1 image not found: ' + Boot);

  WriteLn('[1/3] booting Coherent (root fs on the boot floppy, ' +
    'rootdev doctrine) ...');
  S := TSession.Create(RomLo, RomHi, Boot, Verbose);
  S.BootToShell;
  LoginRoot(S);

  WriteLn('[2/3] swapping in the blank diskette and building the ' +
    'filesystem with Coherent mkfs ...');
  S.InsertDiskette(Blocks);
  S.TypeLine('/etc/mkfs ' + FD_DEVICE + ' ' + IntToStr(Blocks));
  Echo := S.WaitFor('# ', 'mkfs completion prompt');
  if Pos('Can''t find', Echo) > 0 then
    Die('mkfs was not found - aborting');
  S.TypeLine('/etc/mount ' + FD_DEVICE + ' ' + MOUNT_POINT);
  S.WaitFor('# ', 'mount completion prompt');
  { seed the filesystem: one real file copied on by Coherent itself }
  S.TypeLine('cp ' + Src + ' ' + MOUNT_POINT + '/motd');
  S.WaitFor('# ', 'cp completion prompt');
  S.TypeLine('/etc/umount ' + FD_DEVICE);
  S.WaitFor('# ', 'umount completion prompt');
  S.TypeLine('sync');
  S.WaitFor('# ', 'sync completion prompt');

  WriteLn('[3/3] flushing the medium to ', OutPath, ' ...');
  Fs := TFileStream.Create(OutPath, fmCreate);
  try
    if Length(S.Hdc.Floppy.Image) > 0 then
      Fs.WriteBuffer(S.Hdc.Floppy.Image[0], Length(S.Hdc.Floppy.Image));
  finally
    Fs.Free;
  end;
  Size := Length(S.Hdc.Floppy.Image);
  WriteLn('  wrote ', Size, ' bytes (', Size div 512,
    ' blocks) - a Coherent-built filesystem');
  if Size < Int64(Blocks) * 512 div 2 then
    Die('suspiciously small image - the filesystem superblock ' +
      'write may have failed');

  if Verify then
  begin
    WriteLn('[verify] rebooting and mounting the new image ...');
    V := TSession.Create(RomLo, RomHi, Boot, Verbose);
    V.BootToShell;
    LoginRoot(V);
    Img := LoadFileBytes(OutPath);
    SetLength(V.Hdc.Floppy.Image, Length(Img));
    if Length(Img) > 0 then
      Move(Img[0], V.Hdc.Floppy.Image[0], Length(Img));
    V.Hdc.Floppy.Sectors := Length(Img) div 512;
    if Verbose then
      WriteLn('  diskette swapped: fresh image (', Length(Img) div 512,
        ' blocks)');
    V.TypeLine('/etc/mount ' + FD_DEVICE + ' ' + MOUNT_POINT);
    V.WaitFor('# ', 'verify mount prompt');
    V.TypeLine('ls ' + MOUNT_POINT);
    Echo := V.WaitFor('# ', 'ls completion');
    if Pos('motd', Echo) = 0 then
      Die('VERIFY FAILED: the seeded file is not visible on the ' +
        'mounted image');
    V.TypeLine('/etc/umount ' + FD_DEVICE);
    V.WaitFor('# ', 'verify umount prompt');
    WriteLn('  verified: ', MOUNT_POINT, '/motd is present on the ' +
      'mounted image');
  end;
  WriteLn('done: ', OutPath);
end.

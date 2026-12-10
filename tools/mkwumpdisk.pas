{$mode objfpc}{$H+}{$B+}
program mkwumpdisk;

{ Games-disk factory for the C900 software campaign (wump, PHASE 1).
  Derived from tools/mkcoherent.pas (same session/typing machinery;
  the duplication is deliberate - the base factory stays frozen and
  proven). Boots the real Coherent 0.7.3, logs in as root, swaps in
  the PREPARED games disk (wump sources injected offline into a
  mkcoherent-built filesystem image by tools/inject_wump.py), mounts
  it, compiles wump.c with Coherent's OWN cc (the self-hosting
  gate), renames l.out, RUNS the game with scripted keyboard input
  (the runtime gate), unmounts, syncs and flushes the finished
  games disk.

  usage: mkwumpdisk SRC_IMAGE OUT_IMAGE [--verify] [--verbose]
                    [--rom-lo PATH] [--rom-hi PATH] [--boot PATH] }

{ House conventions: [C]/[S]/[TBD] evidence marks; the typing
  protocol and the live space scan-code check below come from the
  proven 5c login suite in this repo (kept verbatim from
  mkcoherent.pas). }



uses
  SysUtils, Classes, C900P.Cpu.K, C900P.Cpu, C900P.Board, C900P.Machine,
  C900P.Cio, C900P.Scc, C900P.Hdc, C900P.Video.Hires;

const
  KERNEL_PARK_PC = $300FC2;      { kernel idle HALT (logical) [C] }
  PARK_STABLE    = 300000;       { pc samples unchanged -> parked [C] }
  MIN_BOOT_STEPS = 3000000;      { ignore parks before this [C] }
  BOOT_STEPS     = 17000000;     { generous cap (parks ~7.0M) [C] }
  SETTLE_STEPS   = 100000;       { after key consumption, before next [C] }
  CONSUME_STEPS  = 600000;       { cap waiting for one key to be read [C] }
  PROMPT_TIMEOUT = 8000000;     { cap waiting for a prompt/echo [C] }
  CC_TIMEOUT     = 1900000000;  { cc compile budget - the self-hosting
                              gate may legitimately take billions of
                              steps [TBD: pin from the first green run] }
  GAME_TIMEOUT   = 50000000;    { game start budget (fork+exec+fs page-ins) }
  DEFAULT_BLOCKS = 2300;         { C900 720K floppy (Rel. Notes s4) }
  HD_DEVICE   = '/dev/hd0';   { build target: the hard-disk channel:
                              the root fs lives on the floppy and must
                              stay intact (rootdev doctrine) [C: CI 48087279463] }
  MOUNT_POINT = '/f0';

type
  TSession = class(TObject)
  public
    Cpu: TCore;
    Board: TBoard;
    Console: array of Byte;
    Kbd: TZ8036CIO;
    Hdc: THardDiskController;
    Verbose: Boolean;
    constructor Create(const ARomLo, ARomHi, ABoot: string;
      AVerbose: Boolean);
    procedure TapStep;
    procedure Run(N: LongWord);
    procedure BootToShell;
    procedure TypeLine(const S: string);
    function WaitFor(const Needle, What: string; Budget: Int64 = -1): string;
    function WaitScreen(const Needle, What: string): string;
    function RamContains(const Sub: string): Boolean;
    function EchoSince(Mark: LongInt): string;
    function TailText(N: LongInt): string;
    procedure InsertHardDisk(Blocks: LongInt);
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

function RamHash(Mem: PByteArray; N: LongWord): LongWord;
var
  I: LongWord;
  H: LongWord;
begin
  H := $811C9DC5;
  for I := 0 to N - 1 do
    H := (H xor Mem^[I]) * $01000193;
  Result := H;
end;

procedure DumpFile(const Name: string; P: Pointer; N: LongWord);
var
  Fs: TFileStream;
begin
  Fs := TFileStream.Create(Name, fmCreate);
  try
    if N > 0 then
      Fs.WriteBuffer(P^, N);
  finally
    Fs.Free;
  end;
end;

function LoadFileBytes(const Path: string): TByteArr;
var
  Fs: TFileStream;
  N: LongInt;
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
    login suite in this repo) }
  MakeMachine('hires', Cpu, Board, ABoot, ABoot, ARomLo, ARomHi, 1024);
  Kbd := TZ8036CIO(Board.Keyboard);
  Hdc := THardDiskController(Board.Hdc);
  if Kbd = nil then
    Die('keyboard CIO not attached');
  if Hdc = nil then
    Die('PDMAC card not attached');
end;

function TSession.RamContains(const Sub: string): Boolean;
var
  J, K, M: LongWord;
  Ok: Boolean;
begin
  { the 5c suite locates the getty prompt literal in physical RAM;
    use it to tell a decode failure from a getty failure }
  Result := False;
  M := Length(Sub);
  if M = 0 then
    Exit;
  for J := 0 to MEM_SIZE - M do
  begin
    Ok := True;
    for K := 1 to M do
      if Cpu.Mem^[J + K - 1] <> Ord(Sub[K]) then
      begin
        Ok := False;
        Break;
      end;
    if Ok then
      Exit(True);
  end;
end;

procedure TSession.TapStep;
begin
  { tap user-mode write(4) before the step that delivers the trap:
    the interactive shell writes the SCREEN console via write(4)
    syscalls, not the serial SCC [C: 5c suite TapWrite4] }
  if (Cpu.TrapReq = 3) and (not Cpu.SysMode) and
     ((Cpu.TrapOpWord and 255) = 4) then
  begin
    SetLength(Console, Length(Console) + 1);
    Console[High(Console)] := Cpu.Rw(12) and 255;
  end;
  Board.Step;
end;

procedure TSession.Run(N: LongWord);
var
  I: LongWord;
begin
  for I := 1 to N do
    TapStep;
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
    TapStep;
    Inc(Total);
    if Cpu.Pc = LastPc then
      Inc(Same)
    else
    begin
      LastPc := Cpu.Pc;
      Same := 0;
    end;
    if (Total mod 500000) = 0 then
      WriteLn('  [trace] step=', Total,
        ' hash=', IntToHex(RamHash(Cpu.Mem, $100000), 8),
        ' pc=', IntToHex(Cpu.Pc, 6));
    { The first HALT at 0x300FC2 (~7.15M steps) is a TRANSIENT
      mid-boot idle park: the kernel halts waiting for the timer VI,
      wakes ~every 65534 steps and continues the boot. Lockstep RAM
      hashes against the Python oracle match through 7.15M and diverge
      only because the oracle keeps running to the cap. Mirror the
      oracle exactly: park = pc stable > PARK_STABLE (never fires,
      timer wakes cap it at 65534) or the BOOT_STEPS cap, verified
      pc = the idle park. [C: differential hash run 2026-12-08] }
    if (Same > PARK_STABLE) or (Total >= BOOT_STEPS) then
      if Cpu.Pc = KERNEL_PARK_PC then
      begin
        if Verbose then
          WriteLn('  kernel parked (halt at hex 300FC2) after ', Total,
            ' steps');
        if THiResConsole(Board.Video).LoadKernelFont(Cpu.Mem, $A3AE6) =
          $FFFFFFFF then
          Die('kernel font table not found in RAM (screen decode unavailable)');
        if Pos('# ', THiResConsole(Board.Video).KernelText) = 0 then
        begin
          DumpFile('park-mem.bin', Cpu.Mem, MEM_SIZE);
          DumpFile('park-vram.bin', THiResConsole(Board.Video).Vram,
            HIRES_VRAM_SIZE);
          WriteLn('  [diag] console tap tail: ' + TailText(400));
          WriteLn('  [diag] kernel font base: ' +
            IntToHex(THiResConsole(Board.Video).KernelFontBase, 8));
          WriteLn('  [diag] ROM-console screen decode (64x24):');
          WriteLn(THiResConsole(Board.Video).TextJoined);
          WriteLn('  [diag] kernel-console screen decode (85x32):');
          WriteLn(THiResConsole(Board.Video).KernelText);
          Die('parked, but the screen does not show the root shell prompt');
        end;
        Exit;
      end;
  end;
  Die('boot did not reach the kernel idle park; halt=' +
    IntToStr(Ord(Cpu.Halt)) + ' pc=' + IntToHex(Cpu.Pc, 6) +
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
      Die('cannot type character ' + IntToStr(Ord(Ch)) +
        ' (no ktab entry; the typed alphabet is lowercase letters, ' +
        'digits and - = [ ] ; apostrophe backslash , . / * space)');
    Kbd.Press(Char(Code));
    N := 0;
    repeat
      TapStep;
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
  N := Length(Console);
  if N <= Mark then
    Exit('');
  SetLength(Result, N - Mark);
  for I := Mark to N - 1 do
    Result[I - Mark + 1] := Chr(Console[I]);
end;

function TSession.TailText(N: LongInt): string;
var
  I, Len, Start: LongInt;
begin
  Len := Length(Console);
  if N > Len then
    N := Len;
  Start := Len - N;
  SetLength(Result, N);
  for I := 0 to N - 1 do
    Result[I + 1] := Chr(Console[Start + I]);
end;

function TSession.WaitFor(const Needle, What: string; Budget: Int64): string;
var
  Mark, LastLen, Len, L, I, J, Start: LongInt;
  N: Int64;
  Ok: Boolean;
begin
  if Budget <= 0 then
    Budget := PROMPT_TIMEOUT;
  Mark := Length(Console);
  L := Length(Needle);
  LastLen := -1;
  N := 0;
  Ok := False;
  { Window match over the recent console tail instead of the exact
    tail: the shell prompt may predate this call (it can arrive during
    TypeLine's settle steps) and cursor-control bytes may follow it
    (observed after the 'cd' builtin [C: CI run 48567728068]). Unique
    needles (the game text) keep the gate strong; the '# ' waits are
    pacing only - typed keys buffer in the keyboard until the shell
    reads them. Checked on the first iteration and whenever the
    console grows. }
  while (N < Budget) and (not Ok) do
  begin
    TapStep;
    Inc(N);
    if (N mod 50000000) = 0 then
      WriteLn('  [wait] ', What, ' ... ', N, ' steps');
    Len := Length(Console);
    if (Len <> LastLen) or (N = 1) then
    begin
      LastLen := Len;
      if Len >= L then
      begin
        Start := Len - 200;
        if Start < 0 then
          Start := 0;
        for I := Start to Len - L do
        begin
          Ok := True;
          for J := 0 to L - 1 do
            if Console[I + J] <> Ord(Needle[J + 1]) then
            begin
              Ok := False;
              Break;
            end;
          if Ok then
            Break;
        end;
      end;
    end;
  end;
  if not Ok then
    Die('timeout waiting for ' + What + '; console tail: ' +
      TailText(160));
  Result := EchoSince(Mark);
end;

function TSession.WaitScreen(const Needle, What: string): string;
var
  N, I: LongWord;
  Txt: string;
begin
  { getty's login prompt and the typed-line echo live on the SCREEN
    bitmap, not in the write(4) stream [C: 5c suite checks KernelText
    for exactly these two]; decode the hi-res screen via the kernel
    font every 100k steps }
  Txt := '';
  N := 0;
  while N < PROMPT_TIMEOUT do
  begin
    for I := 1 to 100000 do
      TapStep;
    Inc(N, 100000);
    Txt := THiResConsole(Board.Video).KernelText;
    if Pos(Needle, Txt) > 0 then
      Exit(Txt);
  end;
  Die('timeout (screen) waiting for ' + What + '; needle in RAM: ' +
    BoolToStr(RamContains(Needle), True) + '; screen: [' + Txt +
    ']; write(4) tail: ' + TailText(160));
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
      ' dma=' + IntToHex(E.Dma, 6);
  end;
end;

procedure TSession.InsertHardDisk(Blocks: LongInt);
begin
  { blank the HARD-DISK channel mid-session. The kernel roots on the
    FLOPPY (rootdev doctrine, docs/07 of the oracle): the original fd1
    recipe blanked the floppy - the RUNNING ROOT FILESYSTEM - and the
    first uncached page-in after that fed zero pages into the shell,
    which died in a storm of sh 'Argument too long' errors (zero-filled
    words longer than STRSIZE) [C: CI run 48087279463]. The hd channel
    only carries the boot image as a boot convenience and the kernel
    never mounts it, so it is safe to blank; /dev/hd0 is proven
    mountable in-session (server-config milestone, docs/07 15.2). }
  SetLength(Hdc.Hd.Image, Blocks * 512);
  if Blocks > 0 then
    FillChar(Hdc.Hd.Image[0], Blocks * 512, 0);
  Hdc.Hd.Sectors := Blocks;
  if Verbose then
    WriteLn('  hard-disk medium swapped: ', Blocks, ' blocks');
end;

{ getty -> root login -> '# ' prompt (the proven 5c chain), then a
  live space-code check: the typed 'ls /etc' line must come back in
  the console echo with the space intact. }
procedure LoginRoot(S: TSession);
var
  Echo: string;
begin
  S.TypeLine('/etc/getty');
  S.WaitScreen('Coherent login: ', 'the login prompt');
  S.TypeLine('root');
  S.WaitFor('# ', 'the root shell prompt');
  S.TypeLine('ls /etc');
  { space proof: the typed-line echo reaches the console as a BLOCK
    write (invisible to the write(4) tap) and the kernel-screen decode
    renders it with a spurious gap [C: run 48085719983: '#l s /etc'],
    so assert the RESULT: 'ls /etc' with a working space lists the
    directory - mkfs/umount are /etc entries that never appear on
    the boot screen }
  S.WaitScreen('umount', 'the ls /etc listing (space scan code)');
  Echo := S.WaitFor('# ', 'space-check prompt');
  if Pos('mkfs', THiResConsole(S.Board.Video).KernelText) = 0 then
    Die('SPACE SCAN CODE NOT VERIFIED: ls /etc did not list the ' +
      'directory (' + S.TailText(80) + '). The ktab space entry ' +
      'lives in the uncommitted boot ROM; adjust the space entry in ' +
      'tools/mkcoherent.pas and re-run.');
  if S.Verbose then
    WriteLn('  logged in as root; space scan code verified live');
end;

var
  SrcPath, OutPath, RomLo, RomHi, Boot, A, Echo: string;
  I: LongInt;
  Verify, Verbose: Boolean;
  S, V: TSession;
  Fs: TFileStream;
  Size: Int64;

{ Swap the hard-disk medium for a PREPARED image (the games disk with
  the wump sources injected offline). Same discipline as the blank-disk
  swap in the base factory: the kernel roots on the FLOPPY (rootdev
  doctrine), so the hd channel is safe to swap mid-session [C: the
  mkcoherent campaign, CI 48087279463 for the doctrine itself]. }
procedure SwapInImage(S: TSession; const Path: string);
var
  Img: TByteArr;
begin
  Img := LoadFileBytes(Path);
  if (Length(Img) mod 512) <> 0 then
    Die('image ' + Path + ' is not block-aligned');
  SetLength(S.Hdc.Hd.Image, Length(Img));
  if Length(Img) > 0 then
    Move(Img[0], S.Hdc.Hd.Image[0], Length(Img));
  S.Hdc.Hd.Sectors := Length(Img) div 512;
  if S.Verbose then
    WriteLn('  hard-disk medium swapped: ', Path, ' (',
      Length(Img) div 512, ' blocks)');
end;

begin
  SrcPath := '';
  OutPath := '';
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
    if A = '--rom-lo' then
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
    else if SrcPath = '' then
      SrcPath := A
    else if OutPath = '' then
      OutPath := A
    else
      Die('unexpected argument: ' + A);
    Inc(I);
  end;
  if (SrcPath = '') or (OutPath = '') then
    Usage;
  if not FileExists(RomLo) then
    Die('boot EPROM (low) not found: ' + RomLo + ' - run ' +
      'tools/fetch_roms.sh first (dumps are untracked by policy)');
  if not FileExists(RomHi) then
    Die('boot EPROM (high) not found: ' + RomHi + ' - run ' +
      'tools/fetch_roms.sh first (dumps are untracked by policy)');
  if not FileExists(Boot) then
    Die('Coherent Vol 1 image not found: ' + Boot);
  if not FileExists(SrcPath) then
    Die('prepared games disk not found: ' + SrcPath +
      ' - build one with tools/mkcoherent.pas then tools/inject_wump.py');

  WriteLn('[1/5] booting Coherent (root fs on the boot floppy, ' +
    'rootdev doctrine) ...');
  S := TSession.Create(RomLo, RomHi, Boot, Verbose);
  S.BootToShell;
  LoginRoot(S);

  WriteLn('[2/5] swapping in the games disk (wump sources injected) ' +
    'and mounting ...');
  SwapInImage(S, SrcPath);
  S.TypeLine('/etc/mount ' + HD_DEVICE + ' ' + MOUNT_POINT);
  Echo := S.WaitFor('# ', 'mount prompt');
  S.TypeLine('cd ' + MOUNT_POINT);
  S.WaitFor('# ', 'cd prompt');

  WriteLn('[3/5] SELF-HOSTING GATE: compiling wump.c with Coherent''s ' +
    'own cc ...');
  S.TypeLine('cc wump.c');
  Echo := S.WaitFor('# ', 'cc completion prompt', CC_TIMEOUT);
  WriteLn('  cc returned to the shell');
  if Verbose then
  begin
    WriteLn('  [diag] screen decode after cc:');
    WriteLn(THiResConsole(S.Board.Video).KernelText);
  end;
  S.TypeLine('mv l.out wump');
  S.WaitFor('# ', 'mv completion prompt');

  WriteLn('[4/5] RUNTIME GATE: playing wump inside the emulator ...');
  S.TypeLine('./wump');
  S.WaitFor('Instructions? (y-n) ', 'the wump instructions prompt',
    GAME_TIMEOUT);
  S.TypeLine('n');
  S.WaitFor('You are in room', 'the wump game screen (room stats)',
    GAME_TIMEOUT);
  WriteLn('  wump is ALIVE: room stats reached the console');
  WriteLn('  [diag] console tail: ' + S.TailText(400));
  S.TypeLine('q');
  S.WaitFor('# ', 'wump exit (q) back to the shell');
  S.TypeLine('/etc/umount ' + HD_DEVICE);
  S.WaitFor('# ', 'umount prompt');
  S.TypeLine('sync');
  S.WaitFor('# ', 'sync prompt');

  WriteLn('[5/5] flushing the games disk to ', OutPath, ' ...');
  Fs := TFileStream.Create(OutPath, fmCreate);
  try
    if Length(S.Hdc.Hd.Image) > 0 then
      Fs.WriteBuffer(S.Hdc.Hd.Image[0], Length(S.Hdc.Hd.Image));
  finally
    Fs.Free;
  end;
  Size := Length(S.Hdc.Hd.Image);
  WriteLn('  wrote ', Size, ' bytes (', Size div 512,
    ' blocks) - a Coherent-built games disk');
  if Size < 1000000 then
    Die('suspiciously small games disk - the compile may have failed');

  if Verify then
  begin
    WriteLn('[verify] rebooting and replaying the game from the ' +
      'flushed disk ...');
    V := TSession.Create(RomLo, RomHi, Boot, Verbose);
    V.BootToShell;
    LoginRoot(V);
    SwapInImage(V, OutPath);
    V.TypeLine('/etc/mount ' + HD_DEVICE + ' ' + MOUNT_POINT);
    V.WaitFor('# ', 'verify mount prompt');
    V.TypeLine('ls ' + MOUNT_POINT);
    { ls listings are BLOCK writes, invisible to the write(4) tap (the
      space-check lesson from the base factory): assert on the decoded
      kernel screen }
    V.WaitScreen('wump', 'the ls /f0 listing (the game binary)');
    V.WaitFor('# ', 'ls completion');
    V.TypeLine('cd ' + MOUNT_POINT);
    V.WaitFor('# ', 'cd prompt');
    V.TypeLine('./wump');
    V.WaitFor('Instructions? (y-n) ',
      'verify: the wump instructions prompt', GAME_TIMEOUT);
    V.TypeLine('n');
    V.WaitFor('You are in room', 'verify: the wump game screen',
      GAME_TIMEOUT);
    V.TypeLine('q');
    V.WaitFor('# ', 'verify: wump exit');
    V.TypeLine('/etc/umount ' + HD_DEVICE);
    V.WaitFor('# ', 'verify umount prompt');
    WriteLn('  verified: the games disk boots, mounts, lists and plays wump');
  end;
  WriteLn('done: ', OutPath);
end.

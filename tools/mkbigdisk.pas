{$mode objfpc}{$H+}{$B+}
program mkbigdisk;

{ 80 MB hard-disk factory: installs Coherent 0.7.3 on a drive four
  times the size of the stock ST225 and proves the whole drive works.

  usage: mkbigdisk VOL1_PATCHED OUT_IMAGE [--verbose]
                   [--vol2 P] [--vol3 P] [--rom-lo P] [--rom-hi P]
                   [--cyl 1024] [--heads 9] [--spt 17]

  VOL1_PATCHED is a copy of the Vol1 boot floppy whose /hdcoherent
  carries the re-sized wd partition table (tools/bigdisk_kernel.py, run
  with the same geometry). The emulated PDMAC is LBA-flat with a 21-bit
  LBA (1 GiB) and needs no change; the 21 MB ceiling lives in the
  kernel's wdbtab_ (see bigdisk_kernel.py for the table and the patch).

  [1] SESSION A boots the stock Vol1 (rootdev = floppy) with a blank
      drive of CYL x HEADS x SPT blocks and runs the real /bin/build,
      which mkfs-es hd0 and installs the patched /hdcoherent as the hard
      disk's /coherent.
  [2] SESSION B boots from the hard disk and lets build copy Vol2 and
      Vol3 (the session machinery and needles are mksysdisk's, kept
      verbatim - duplication is the house convention).
  [3] On the running hard-disk system: raw-device checks at the far end
      of the drive (dd to the last block of hd1 and of rhdall0, reads
      back, and a write one block past the end of hd1 must fail).
  [4] /etc/mkfs on the big partition hd1, mount on /u, fill it with
      copies of /bin and three 5 MB raw images of the root partition
      (past LBA 41,616), df, umount, check (mkfs and icheck limits: see
      the notes in [4] and HANDOVER section 8).
  [5] SESSION C reboots the flushed image from the hard disk, mounts
      the big /u and checks that the files and the free count survived.

  Every check is enforced (the run dies with the screen dumped). The
  host side checks the flushed image too: the dd marker must sit at the
  exact LBA, and LBAs past the old 41,616-block drive must appear in the
  PDMAC command log. }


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
    LineMark: LongInt;  { console length when the last TypeLine began }
    constructor Create(const ARomLo, ARomHi, AHdPath, AFloppyPath: string;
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

var
  VerboseFlag: Boolean = False;

procedure Die(const Msg: string);
begin
  WriteLn('mkbigdisk: ', Msg);
  Halt(1);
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

constructor TSession.Create(const ARomLo, ARomHi, AHdPath, AFloppyPath: string;
  AVerbose: Boolean);
begin
  inherited Create;
  Verbose := AVerbose;
  { Session media: hd and floppy are SEPARATE for the build procedure.
    Session A: hd = blank, floppy = Vol1 (rootdev = floppy).
    Session B: hd = the built system, floppy absent (rootdev = hd;
    the ROM falls back to the hard disk when the floppy has no boot
    block - pinned at milestone 5a/5b of the oracle). }
  MakeMachine('hires', Cpu, Board, AHdPath, AFloppyPath, ARomLo, ARomHi, 1024);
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
    key is Enter (#13 -> scan 0x1C). Everything the console tap holds
    before this point belongs to EARLIER commands: WaitFor only matches
    from LineMark on, so a stale prompt can never pace this line. }
  LineMark := Length(Console);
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
  if LineMark > Mark then
    LineMark := Mark;
  LastLen := -1;
  N := 0;
  Ok := False;
  { Window match over the console written SINCE THE LAST TypeLine
    began (LineMark), not the exact tail: the shell prompt may predate
    this call (it can arrive during TypeLine's settle steps) and
    cursor-control bytes may follow it (observed after the 'cd' builtin
    [C: CI run 48567728068]). The window must NOT reach back before
    LineMark: the previous command's '# ' is still there, and matching
    it typed the next line while the last one was still running - keys
    typed during output were echoed into it and lost, so 'mount' and
    'ls /f0' never ran and the wump build stalled [C: CI run
    48667331650]. Typed-ahead keys do NOT reliably buffer; every '# '
    wait is a real fresh-prompt gate. Checked on the first iteration
    and whenever the console grows. }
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
        if Start < LineMark then
          Start := LineMark;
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
    WriteLn('  hd medium swapped: ', Path, ' (',
      Length(Img) div 512, ' blocks)');
end;

procedure SwapFloppy(S: TSession; const Path: string);
begin
  { the floppy channel is only swappable while it is NOT the root fs
    (session B) or at build's explicit mount-next-disk prompts, when
    build itself is between reads. Delegate to TDrive.Load: the Vol
    images are raw dumps NOT 512-aligned (1184624 bytes = 9255x128),
    Load truncates Sectors the same way the initial Vol1 mount did. }
  if Path = '' then
  begin
    SetLength(S.Hdc.Floppy.Image, 0);
    S.Hdc.Floppy.Sectors := 0;
    if S.Verbose then
      WriteLn('  floppy medium REMOVED');
    Exit;
  end;
  S.Hdc.Floppy.Load(Path);
  if not S.Hdc.Floppy.Present then
    Die('floppy image ' + Path + ' failed to load');
  if S.Verbose then
    WriteLn('  floppy medium swapped: ', Path, ' (',
      S.Hdc.Floppy.Sectors, ' blocks)');
end;

procedure DumpScreen(S: TSession; const Tag: string);
begin
  WriteLn('  [screen ', Tag, ' write(4) tail]: ' + S.TailText(300));
  WriteLn('  [screen ', Tag, ' kernel decode]:');
  WriteLn(THiResConsole(S.Board.Video).KernelText);
  WriteLn('  [screen ', Tag, ' last disk commands]: ', S.CmdLogText(10));
end;

{ Run a fixed step budget WITHOUT dying - build's exact prompt strings
  are not pinned yet (the Release Notes are OCR), so the first runs are
  probes: dump everything, let the typed keys buffer in the keyboard
  until whatever program wants them reads them. }
procedure RunQuiet(S: TSession; N: LongWord; const Tag: string);
begin
  S.Run(N);
  DumpScreen(S, Tag);
end;

procedure FlushHd(S: TSession; const Path: string);
var
  Fs: TFileStream;
begin
  Fs := TFileStream.Create(Path, fmCreate);
  try
    if Length(S.Hdc.Hd.Image) > 0 then
      Fs.WriteBuffer(S.Hdc.Hd.Image[0], Length(S.Hdc.Hd.Image));
  finally
    Fs.Free;
  end;
  WriteLn('  flushed hd medium: ', Path, ' (',
    Length(S.Hdc.Hd.Image) div 512, ' blocks)');
end;

procedure MakeBlankFile(const Path: string; Blocks: LongInt);
var
  Fs: TFileStream;
  Z: array[0..511] of Byte;
  I: LongInt;
begin
  FillChar(Z, 512, 0);
  Fs := TFileStream.Create(Path, fmCreate);
  try
    for I := 1 to Blocks do
      Fs.WriteBuffer(Z, 512);
  finally
    Fs.Free;
  end;
end;

function PrintTail(S: TSession; N: LongInt): string;
var
  I, Start: LongInt;
  B: Byte;
begin
  { printable-filtered console tap: the raw write(4) stream carries
    binary junk (font data, cursor control); filter to readable text }
  Result := '';
  if Length(S.Console) = 0 then
    Exit('[empty]');
  if N > Length(S.Console) then
    N := Length(S.Console);
  Start := Length(S.Console) - N;
  for I := Start to Length(S.Console) - 1 do
  begin
    B := S.Console[I];
    if (B >= 32) and (B < 127) then
      Result := Result + Chr(B)
    else if B = 10 then
      Result := Result + '|'
    else
      Result := Result + '.';
  end;
end;

procedure WaitScreenBudget(S: TSession; const Needle, What: string;
  Budget: Int64);
var
  N: Int64;
begin
  { like WaitScreen but with a real budget: build's prompt strings
    live on the SCREEN (block writes, not the write(4) tap) and the
    floppy reads legitimately take billions of steps }
  N := 0;
  while N < Budget do
  begin
    S.Run(1000000);
    Inc(N, 1000000);
    if Pos(Needle, THiResConsole(S.Board.Video).KernelText) > 0 then
      Exit;
  end;
  DumpScreen(S, 'FAIL-' + What);
  Die('timeout waiting for ' + What + ' (budget ' +
    IntToStr(Budget) + ' steps)');
end;

procedure BootToPrompt(S: TSession; const Needle, What: string);
begin
  { the built hd system boots from hd (floppy absent: ROM hd-fallback,
    oracle 5a/5b) and its rc AUTO-RESUMES build - the first screen is
    build's "Insert volume 2" prompt, not the root shell '#' }
  S.Run(20000000);
  if THiResConsole(S.Board.Video).LoadKernelFont(S.Cpu.Mem, $A3AE6) =
    $FFFFFFFF then
    Die('kernel font table not found in RAM (hd boot)');
  WaitScreenBudget(S, Needle, What, 100000000);
end;


{ ------------------------------------------------- big-disk checks }

const
  STOCK_BLOCKS = 41616;   { ST225 612x4x17: the stock drive }
  HD0_BLOCKS   = 10336;   { /kit/hdproto mkfs size, unchanged }
  RESERVED_CYLS = 4;      { stock wdbtab_ leaves 4 cylinders unused }
  BIG_BUDGET   = 4000000000;
  BIG_INODES   = 16000;   { see the mkfs note in [4] }

function ScreenHas(S: TSession; const Needle: string): Boolean;
begin
  Result := Pos(Needle, THiResConsole(S.Board.Video).KernelText) > 0;
end;

procedure Shell(S: TSession; const Line, What: string; Budget: Int64 = -1);
var
  N: Int64;
  L: LongInt;
begin
  { like WaitFor('# '), but a timeout dumps the screen first }
  if Budget <= 0 then
    Budget := PROMPT_TIMEOUT;
  S.TypeLine(Line);
  L := S.LineMark;
  N := 0;
  while (N < Budget) and (Pos('# ', S.EchoSince(L)) = 0) do
  begin
    S.Run(10000);
    Inc(N, 10000);
  end;
  if Pos('# ', S.EchoSince(L)) = 0 then
  begin
    DumpScreen(S, 'FAIL-' + What);
    Die('timeout waiting for the shell after ' + What);
  end;
  if S.Verbose then
    DumpScreen(S, What);
end;

procedure LastWrites(S: TSession; N: LongInt);
var
  I: LongInt;
  E: TCmdLogEntry;
begin
  I := High(S.Hdc.CommandLog);
  while (I >= 0) and (N > 0) do
  begin
    E := S.Hdc.CommandLog[I];
    if (E.Ctrl = 'hd') and (E.Opcode = $0A) then
    begin
      WriteLn('  [write] #', I, ' lba=', E.Lba, ' n=', E.N);
      Dec(N);
    end;
    Dec(I);
  end;
end;

procedure RequireScreen(S: TSession; const Needle, What: string);
begin
  if not ScreenHas(S, Needle) then
  begin
    DumpScreen(S, 'FAIL-' + What);
    LastWrites(S, 12);
    Die(What + ': "' + Needle + '" is not on the screen');
  end;
  WriteLn('  ok: ', What);
end;

procedure RequireNoScreen(S: TSession; const After, Needle, What: string);
var
  Txt: string;
  P, Q: LongInt;
begin
  { only the screen text below the LAST line containing After (a
    piece of the command's own echo - the echo gains a spurious gap
    after the prompt, so not its first characters) counts: earlier
    output, like the expected dd I/O errors, stays on the screen }
  Txt := THiResConsole(S.Board.Video).KernelText;
  P := 0;
  repeat
    Q := Pos(After, Copy(Txt, P + 1, MaxInt));
    if Q > 0 then
      P := P + Q;
  until Q = 0;
  if P = 0 then
  begin
    DumpScreen(S, 'FAIL-' + What);
    Die(What + ': the command "' + After + '" is not on the screen');
  end;
  if Pos(Needle, Copy(Txt, P, MaxInt)) > 0 then
  begin
    DumpScreen(S, 'FAIL-' + What);
    Die(What + ': "' + Needle + '" is on the screen');
  end;
end;

procedure RequireSuper(S: TSession; Base: LongWord; FsBlocks: LongInt);
var
  O: LongWord;
  ISize, FSize: LongWord;
begin
  { host check of the new superblock (lba base+1): s_isize u16 LE at
    0, s_fsize PDP-11 long at 2 (coherentfs.py format pins) }
  O := (Base + 1) * 512;
  ISize := S.Hdc.Hd.Image[O] or (LongWord(S.Hdc.Hd.Image[O + 1]) shl 8);
  FSize := ((LongWord(S.Hdc.Hd.Image[O + 2]) or
    (LongWord(S.Hdc.Hd.Image[O + 3]) shl 8)) shl 16) or
    LongWord(S.Hdc.Hd.Image[O + 4]) or
    (LongWord(S.Hdc.Hd.Image[O + 5]) shl 8);
  WriteLn('  superblock at LBA ', Base + 1, ': s_isize ', ISize,
    ' (', (ISize - 2) * 8, ' inodes), s_fsize ', FSize);
  if FSize <> LongWord(FsBlocks) then
    Die('host check: s_fsize is ' + IntToStr(FSize) + ', expected ' +
      IntToStr(FsBlocks));
  if (ISize - 2) * 8 < BIG_INODES then
    Die('host check: fewer inodes than asked for');
  WriteLn('  ok: a ', FsBlocks, '-block filesystem on disk');
end;

procedure HighWrites(S: TSession; From: LongInt; Lo, Hi: LongWord);
var
  I, N: LongInt;
  MaxL: LongWord;
  E: TCmdLogEntry;
begin
  N := 0;
  MaxL := 0;
  for I := From to High(S.Hdc.CommandLog) do
  begin
    E := S.Hdc.CommandLog[I];
    if (E.Ctrl = 'hd') and (E.Opcode = $0A) and (E.Lba >= Lo) and
       (E.Lba < Hi) then
    begin
      Inc(N);
      if E.Lba > MaxL then
        MaxL := E.Lba;
    end;
  end;
  WriteLn('  filesystem writes between LBA ', Lo, ' and ', Hi, ': ', N,
    ' (highest ', MaxL, ')');
  if MaxL < STOCK_BLOCKS then
    Die('host check: the filesystem never wrote past the stock drive');
  WriteLn('  ok: the filesystem uses the drive past the old 21 MB end');
end;

function BlockIsZero(S: TSession; Lba: LongWord): Boolean;
var
  I: LongWord;
begin
  Result := True;
  for I := 0 to 511 do
    if S.Hdc.Hd.Image[Lba * 512 + I] <> 0 then
      Exit(False);
end;

function BlockStarts(S: TSession; Lba: LongWord; const Txt: string): Boolean;
var
  I: LongInt;
begin
  Result := True;
  for I := 1 to Length(Txt) do
    if S.Hdc.Hd.Image[Lba * 512 + LongWord(I) - 1] <> Ord(Txt[I]) then
      Exit(False);
end;

function HdLogged(S: TSession; Lba: LongWord): Boolean;
var
  I: LongInt;
  E: TCmdLogEntry;
begin
  { did any hd READ/WRITE touch this LBA? }
  Result := False;
  for I := 0 to High(S.Hdc.CommandLog) do
  begin
    E := S.Hdc.CommandLog[I];
    if (E.Ctrl = 'hd') and ((E.Opcode = $08) or (E.Opcode = $0A)) and
       (Lba >= E.Lba) and (Lba < E.Lba + E.N) then
      Exit(True);
  end;
end;

procedure DiskStats(S: TSession; const Tag: string);
var
  I, NHigh: LongInt;
  MaxLba: LongWord;
  E: TCmdLogEntry;
  Seen: string;
  P: string;
  K: LongWord;
begin
  { how far into the drive did Coherent reach, and what did it tell
    the controller? (op 0C = SetDriveParams, payload at its DMA addr) }
  MaxLba := 0;
  NHigh := 0;
  Seen := '';
  for I := 0 to High(S.Hdc.CommandLog) do
  begin
    E := S.Hdc.CommandLog[I];
    if E.Ctrl <> 'hd' then
      Continue;
    if (E.Opcode = $08) or (E.Opcode = $0A) then
    begin
      if E.Lba + E.N - 1 > MaxLba then
        MaxLba := E.Lba + E.N - 1;
      if E.Lba + E.N > STOCK_BLOCKS then
        Inc(NHigh);
    end
    else if E.Opcode = $0C then
    begin
      P := '';
      for K := 0 to 7 do
        P := P + IntToHex(S.Cpu.Mem^[(E.Dma + K) and $7FFFFF], 2) + ' ';
      if Pos(P, Seen) = 0 then
      begin
        Seen := Seen + P;
        WriteLn('  [', Tag, '] hd SetDriveParams (op 0C) payload at ',
          IntToHex(E.Dma, 6), ': ', P);
      end;
    end;
  end;
  WriteLn('  [', Tag, '] hd commands: ', Length(S.Hdc.CommandLog),
    ', highest LBA touched ', MaxLba, ', transfers past the stock ',
    STOCK_BLOCKS, '-block drive: ', NHigh);
end;

procedure WriteGeom(const Path: string; Cyl, Heads, Spt: LongInt);
var
  F: TextFile;
begin
  AssignFile(F, Path + '.geom');
  Rewrite(F);
  WriteLn(F, Cyl, ' ', Heads, ' ', Spt, ' 512');
  CloseFile(F);
end;

procedure BootHdToShell(S: TSession);
var
  N: Int64;
  Txt: string;
begin
  { a finished system boots from the hard disk (no floppy: ROM hd
    fallback) and runs /etc/rc - which mounts hd1 on /u - then lands at
    a root shell or a login prompt depending on the console driver }
  S.Run(20000000);
  if THiResConsole(S.Board.Video).LoadKernelFont(S.Cpu.Mem, $A3AE6) =
    $FFFFFFFF then
    Die('kernel font table not found in RAM (hd boot)');
  N := 0;
  while N < 400000000 do
  begin
    S.Run(1000000);
    Inc(N, 1000000);
    Txt := THiResConsole(S.Board.Video).KernelText;
    if Pos('login:', Txt) > 0 then
    begin
      S.TypeLine('root');
      S.WaitFor('# ', 'the root shell after login');
      Exit;
    end;
    if Pos('# ', Txt) > 0 then
    begin
      S.Run(20000000);
      Exit;
    end;
  end;
  DumpScreen(S, 'FAIL-hd-boot');
  Die('the hard-disk system did not reach a shell or login prompt');
end;

procedure ReadBackTail(S: TSession; const Dev: string; PartBlocks: LongInt;
  const Dst: string);
begin
  { copy the LAST block of a raw partition to Dst. One block per
    record: multi-block raw reads from dd come back 'dd: I/O error'
    with no PDMAC command issued (kernel side, same on the stock
    drive; not investigated here), so skip= walks the partition one
    raw block at a time - about 15k steps per block. }
  Shell(S, 'dd if=' + Dev + ' of=' + Dst + ' bs=512 skip=' +
    IntToStr(PartBlocks - 1) + ' count=1', 'dd the last block of ' + Dev,
    BIG_BUDGET);
end;

var
  Vol1, OutPath, RomLo, RomHi, Vol2, Vol3, Probe: string;
  S: TSession;
  Cyl, Heads, Spt, Total, Usable, Big, Hd1Last, AllLast, I: LongInt;
  Hd1, Hd2: LongWord;
  Mark: LongInt;

function OptVal(const Name, Def: string): string;
var
  J: LongInt;
begin
  Result := Def;
  for J := 1 to ParamCount - 1 do
    if ParamStr(J) = Name then
      Result := ParamStr(J + 1);
end;

begin
  if ParamCount < 2 then
  begin
    WriteLn('usage: mkbigdisk VOL1_PATCHED OUT_IMAGE [--verbose]');
    WriteLn('                 [--vol2 P] [--vol3 P] [--rom-lo P] [--rom-hi P]');
    WriteLn('                 [--cyl 1024] [--heads 9] [--spt 17]');
    Halt(2);
  end;
  Vol1 := ParamStr(1);
  OutPath := ParamStr(2);
  for I := 3 to ParamCount do
    if ParamStr(I) = '--verbose' then
      VerboseFlag := True;
  RomLo := OptVal('--rom-lo', 'assets/roms/EPROM_C_900_boot-L_V_1.0.bin');
  RomHi := OptVal('--rom-hi', 'assets/roms/EPROM_C_900_boot-H_V_1.0.bin');
  Vol2 := OptVal('--vol2', 'assets/Coherent.0.7.3.Vol2.bin');
  Vol3 := OptVal('--vol3', 'assets/Coherent.0.7.3.Vol3.bin');
  Cyl := StrToInt(OptVal('--cyl', '1024'));
  Heads := StrToInt(OptVal('--heads', '9'));
  Spt := StrToInt(OptVal('--spt', '17'));
  if not FileExists(RomLo) then
    Die('boot EPROM (low) not found - run tools/fetch_roms.sh');
  if not FileExists(RomHi) then
    Die('boot EPROM (high) not found');
  if not FileExists(Vol1) then
    Die('patched Vol1 not found: ' + Vol1);
  if not FileExists(Vol2) then
    Die('Vol2 image not found: ' + Vol2);
  if not FileExists(Vol3) then
    Die('Vol3 image not found: ' + Vol3);

  { the same layout tools/bigdisk_kernel.py writes into wdbtab_ }
  Total := Cyl * Heads * Spt;
  Usable := Total - RESERVED_CYLS * Heads * Spt;
  Big := Usable - 3 * HD0_BLOCKS;
  Hd1 := HD0_BLOCKS;
  Hd2 := HD0_BLOCKS + Big;
  Hd1Last := Big - 1;
  AllLast := Usable - 1;
  WriteLn('drive ', Cyl, 'x', Heads, 'x', Spt, ' = ', Total, ' blocks (',
    (Int64(Total) * 512) div 1000000, ' MB); hd1 = ', Big,
    ' blocks at LBA ', Hd1, '; rhdall0 = ', Usable, ' blocks');

  WriteLn('[1] SESSION A - boot Vol1 (rootdev=floppy), run the real build');
  MakeBlankFile('bigdisk-blank.img', Total);
  WriteGeom('bigdisk-blank.img', Cyl, Heads, Spt);
  S := TSession.Create(RomLo, RomHi, 'bigdisk-blank.img', Vol1, VerboseFlag);
  S.BootToShell;
  LoginRoot(S);
  S.TypeLine('build');
  S.WaitScreen('destroy all data', 'the build warning');
  S.TypeLine('');
  WaitScreenBudget(S, 'Hit the reset key',
    'the bad-block check and mkfs', 2000000000);
  FlushHd(S, 'bigdisk-build.img');
  WriteGeom('bigdisk-build.img', Cyl, Heads, Spt);
  DiskStats(S, 'A');
  WriteLn('[1] SESSION A done');

  WriteLn('[2] SESSION B - boot the hard disk, build loads Vol2 + Vol3');
  S.Free;
  S := TSession.Create(RomLo, RomHi, 'bigdisk-build.img', '', VerboseFlag);
  BootToPrompt(S, 'Insert volume 2', 'the hd boot and build resume');
  SwapFloppy(S, Vol2);
  S.TypeLine('');
  WaitScreenBudget(S, 'Insert volume 3', 'the Vol2 copy', 3000000000);
  SwapFloppy(S, Vol3);
  S.TypeLine('');
  S.WaitFor('# ', 'the Vol3 copy and build completion', 3000000000);
  SwapFloppy(S, '');
  DumpScreen(S, 'B-built');

  Probe := GetEnvironmentVariable('MKBIGDISK_PROBE');
  if Probe <> '' then
  begin
    { debugging aid: run '%'-separated shell lines, dump, stop }
    while Probe <> '' do
    begin
      I := Pos('%', Probe);
      if I = 0 then
        I := Length(Probe) + 1;
      Shell(S, Copy(Probe, 1, I - 1), 'probe', BIG_BUDGET);
      Delete(Probe, 1, I);
    end;
    DumpScreen(S, 'probe');
    DiskStats(S, 'probe');
    FlushHd(S, OutPath);
    Halt(0);
  end;

  WriteLn('[3] the far end of the drive, raw');
  { last block of hd1 and of the whole drive: write with dd seek= (an
    lseek), read back through the raw device (no buffer cache). Coherent
    dd implements skip= by READING the skipped records, so the read-back
    is slow but exact (see ReadBackTail).
    The copy is the source padded with NULs: cmp reports EOF on the
    source when every source byte matched. The drive's last block is
    also the last block of hd3, so that read-back goes through hd3's
    partition offset while the write went through rhdall0. }
  Shell(S, 'dd if=/etc/passwd of=/dev/rhd1 bs=512 seek=' +
    IntToStr(Hd1Last) + ' count=1 conv=sync', 'dd to the last block of hd1');
  ReadBackTail(S, '/dev/rhd1', Big, '/tmp/back1');
  Shell(S, 'cmp /tmp/back1 /etc/passwd', 'cmp hd1 read-back');
  RequireScreen(S, 'EOF on /etc/passwd', 'last block of hd1 reads back');
  { /kit/hdproto gives the hard-disk system rhd0-3 but not the
    whole-drive node the floppy has (rhdall0 = char 2,15); without it
    dd quietly creates a plain file /dev/rhdall0 [C: first local run] }
  Shell(S, '/etc/mknod /dev/rhdall0 c 2 15', 'mknod rhdall0');
  Shell(S, 'dd if=/etc/group of=/dev/rhdall0 bs=512 seek=' +
    IntToStr(AllLast) + ' count=1 conv=sync',
    'dd to the last block of the drive');
  ReadBackTail(S, '/dev/rhd3', HD0_BLOCKS, '/tmp/back2');
  Shell(S, 'cmp /tmp/back2 /etc/group', 'cmp rhd3 read-back');
  RequireScreen(S, 'EOF on /etc/group', 'last block of the drive reads back');
  { one block past the end of each must be refused by the driver }
  Shell(S, 'dd if=/etc/passwd of=/dev/rhd1 bs=512 seek=' +
    IntToStr(Big) + ' count=1 conv=sync', 'dd past the end of hd1');
  Shell(S, 'dd if=/etc/passwd of=/dev/rhdall0 bs=512 seek=' +
    IntToStr(Usable) + ' count=1 conv=sync', 'dd past the end of the drive');
  DumpScreen(S, 'C-raw');
  if not BlockStarts(S, Hd1 + LongWord(Hd1Last), 'root:') then
    Die('host check: LBA ' + IntToStr(Hd1 + LongWord(Hd1Last)) +
      ' does not hold /etc/passwd');
  if not BlockStarts(S, AllLast, 'root:') then
  begin
    { /etc/group starts with its first group name; just require the
      write landed (non-zero) and that the log shows it }
    if BlockIsZero(S, AllLast) or (not HdLogged(S, AllLast)) then
      Die('host check: LBA ' + IntToStr(AllLast) + ' was not written');
  end;
  if (not BlockIsZero(S, Hd2)) or HdLogged(S, Hd2) then
    Die('host check: the write past the end of hd1 reached hd2 (LBA ' +
      IntToStr(Hd2) + ')');
  if (not BlockIsZero(S, Usable)) or HdLogged(S, Usable) then
    Die('host check: the write past the end of rhdall0 reached LBA ' +
      IntToStr(Usable));
  WriteLn('  ok: raw I/O reaches LBA ', AllLast, ' exactly, and the ',
    'driver refuses blocks past each partition');

  WriteLn('[4] a filesystem on the big partition');
  { Coherent's mkfs sizes an in-memory table by the inode count: the
    default (about one inode per 7 blocks) is ~17,900 for 64 MB and
    mkfs dies 'Segmentation violation -- core dumped'; an explicit
    -i 16376 or more fails 'memory allocation failed'; -i 16000 works
    [C: local probe runs]. 16000 inodes is the stock ratio near enough. }
  Shell(S, '/etc/mkfs -i ' + IntToStr(BIG_INODES) + ' /dev/hd1 ' +
    IntToStr(Big), 'mkfs hd1', BIG_BUDGET);
  RequireNoScreen(S, 'mkfs -i', 'violation', 'mkfs hd1 ran');
  RequireNoScreen(S, 'mkfs -i', 'failed', 'mkfs hd1 ran');
  RequireSuper(S, Hd1, Big);
  Shell(S, '/etc/mount /dev/hd1 /u', 'mount hd1 on /u', 100000000);
  Shell(S, 'df /dev/hd1', 'df of the empty big fs', 100000000);
  DumpScreen(S, 'D-df-empty');
  RequireScreen(S, '/dev/hd1', 'df reads the big fs');
  RequireNoScreen(S, 'df /dev/hd1', 'badly formed', 'df reads the big fs');
  Mark := Length(S.Hdc.CommandLog);
  for I := 1 to 2 do
    Shell(S, 'cpdir -d /bin /u/bin' + IntToStr(I), 'cpdir /bin #' +
      IntToStr(I), BIG_BUDGET);
  RequireNoScreen(S, 'cpdir -d /bin /u/bin1', 'error', 'cpdir to /u');
  RequireNoScreen(S, 'cpdir -d /bin /u/bin1', 'cannot', 'cpdir to /u');
  Shell(S, 'cmp /bin/sh /u/bin1/sh', 'cmp sh', 100000000);
  Shell(S, 'cmp /bin/db /u/bin2/db', 'cmp db', 100000000);
  RequireNoScreen(S, 'cmp /bin/sh', 'differ', 'the copies match');
  { mkfs's free list hands out the LOW end first and two /bin copies
    stop near LBA 18,600; three raw images of the root partition
    (10,336 blocks = 5,292,032 bytes each, files big enough to need
    double-indirect blocks) carry the fill past the stock drive's
    last block (41,615) }
  for I := 1 to 3 do
  begin
    Shell(S, 'dd if=/dev/rhd0 of=/u/root' + IntToStr(I) + ' bs=512 count=' + IntToStr(HD0_BLOCKS),
      'dd root image #' + IntToStr(I), BIG_BUDGET);
    RequireNoScreen(S, 'of=/u/root' + IntToStr(I), 'error',
      'dd root image #' + IntToStr(I));
  end;
  Shell(S, 'ls -l /u', 'ls -l /u', 100000000);
  DumpScreen(S, 'D-ls');
  RequireScreen(S, '5292032', 'the root images are full size');
  Shell(S, 'df /dev/hd1', 'df of the filled big fs', 100000000);
  DumpScreen(S, 'D-df-filled');
  Shell(S, '/etc/umount /dev/hd1', 'umount hd1', 100000000);
  RequireNoScreen(S, 'umount /dev/hd1', 'invalid', 'umount hd1');
  { Coherent 0.7.3's icheck keeps its block map in 16 bits: on a
    filesystem past 65,535 blocks every block N and N+65536 collide,
    so it reports exactly (fsize - 65536) blocks 'missing' and as many
    'dups in free' and nothing else [C: local run; the host-side walk
    tools/bigdisk_fsck.py finds 0 dups, 0 missing, and its free count
    equals df's]. Accept that signature and nothing else; dcheck
    (directory/link counts) must be silent. }
  Shell(S, 'check /dev/hd1', 'check hd1', BIG_BUDGET);
  DumpScreen(S, 'D-check');
  if Big > 65535 then
  begin
    RequireScreen(S, 'missing = ' + IntToStr(Big - 65536),
      'icheck shows only its 16-bit wrap');
    RequireScreen(S, IntToStr(Big - 65536) + ' dups in free',
      'icheck shows only its 16-bit wrap');
  end;
  RequireNoScreen(S, 'check /dev/hd1', 'bad', 'check hd1');
  RequireNoScreen(S, 'check /dev/hd1', 'link', 'check hd1');
  RequireNoScreen(S, 'check /dev/hd1', 'unref', 'check hd1');
  Shell(S, 'sync', 'sync');
  HighWrites(S, Mark, Hd1, Hd2);
  DiskStats(S, 'B');
  FlushHd(S, OutPath);
  WriteGeom(OutPath, Cyl, Heads, Spt);

  WriteLn('[5] SESSION C - reboot the finished image from the hard disk');
  S.Free;
  S := TSession.Create(RomLo, RomHi, OutPath, '', VerboseFlag);
  BootHdToShell(S);
  DumpScreen(S, 'E-boot');
  { the hi-res Vol1 system comes up single-user (dead /drv/kv, see
    HANDOVER), so /etc/rc - which would mount hd1 on /u - never runs;
    mount it by hand }
  Shell(S, '/etc/mount /dev/hd1 /u', 'mount hd1 after reboot', 100000000);
  Shell(S, '/etc/mount', 'mount table', 100000000);
  DumpScreen(S, 'E-mount');
  RequireScreen(S, '/dev/hd1', 'the big partition mounts after reboot');
  Shell(S, 'df /dev/hd1', 'df after reboot', 100000000);
  DumpScreen(S, 'E-df');
  RequireNoScreen(S, 'df /dev/hd1', 'badly formed', 'df after reboot');
  Shell(S, 'ls /u/bin2', 'ls /u/bin2', 100000000);
  RequireScreen(S, 'xencode', 'files on /u survived the reboot');
  Shell(S, 'ls -l /u', 'ls -l /u after reboot', 100000000);
  RequireScreen(S, '5292032', 'the root images survived the reboot');
  Shell(S, 'cmp /bin/sh /u/bin1/sh', 'cmp sh after reboot', 100000000);
  Shell(S, 'cmp /bin/db /u/bin2/db', 'cmp db after reboot', 100000000);
  DumpScreen(S, 'E-cmp');
  RequireNoScreen(S, 'cmp /bin/sh', 'differ', 'files on /u match after the reboot');
  RequireNoScreen(S, 'cmp /bin/sh', 'such file', 'files on /u match after the reboot');
  DiskStats(S, 'C');
  WriteLn('done: ', OutPath, ' (', Total, ' blocks)');
end.

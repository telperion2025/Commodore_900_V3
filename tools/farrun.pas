{$mode objfpc}{$H+}{$B+}
program farrun;

{ farrun - the Farhaul test harness: mkgames (below) plus the commands
  a real-time game needs: raw key presses, frame-buffer dumps, MMU and
  physical-memory dumps, and the mzrun cycle estimator (maze/bench).

  Extra script lines:
    keys TEXT             press each key with no Enter ('~' = space),
                          running GAP steps after each
    gap STEPS             steps after each 'keys' press (default 200000)
    pbm PATH              dump the 1024x800 bitmap as PBM
    mmu                   print the 64 Z8010 descriptors
    peek HEXADDR N        hex dump N bytes of physical RAM
    cyc BUDGET            estimated Z8001 cycles over BUDGET steps
    cycprompt BUDGET      the same, but stop at a fresh '# ' prompt

  The comment of mkgames follows.

  Scripted Coherent session factory (C900 software campaign, BSD games).
  Same machinery as tools/mksysdisk.pas (copied, not shared, so the wump
  factory stays frozen): session A runs the real Coherent `build` onto a
  blank hard disk, session B reboots from it and feeds Vol2 + Vol3, which
  leaves a full development system (cc, make, ar, yacc, lex) on hd0.
  Then a SESSION SCRIPT drives the machine: floppy swaps, typed lines,
  prompt and screen waits, screen dumps and hd flushes.

  usage: farrun SCRIPT OUT_HD [--verbose] [--from-hd IMG]
    --from-hd IMG   skip the build: boot an already-built dev system.
    --vol1-hd IMG   no build: boot Vol1 from the floppy (root on fd) with
                    IMG on the hard-disk channel; for local tests of the
                    script machinery without Vol3 (no cc there).

  Script lines (one command each; '#' starts a comment line):
    floppy PATH           swap the floppy medium (empty PATH = remove)
    type TEXT             type TEXT + Enter (lowercase alphabet only)
    key TEXT              type TEXT + Enter WITHOUT resetting prompt state
    prompt [BUDGET]       wait for a fresh '# ' (budget in steps)
    screen NEEDLE BUDGET  run until NEEDLE is on the decoded screen
    look NEEDLE BUDGET    the same, but carry on if it never appears
    run STEPS             run a fixed number of steps
    dump TAG              print the decoded screen
    flush PATH            write the hd medium to PATH
    mark TAG              print a progress marker

  NEEDLE is the rest of the line after BUDGET is split off the end. }

{ House conventions: [C]/[S]/[TBD] evidence marks; the typing
  protocol and the live space scan-code check below come from the
  proven 5c login suite in this repo (kept verbatim from
  mkcoherent.pas). }



uses
  SysUtils, Classes, C900P.Cpu.K, C900P.Cpu, C900P.Board, C900P.Machine,
  C900P.Cio, C900P.Scc, C900P.Hdc, C900P.Video.Hires, C900P.Mmu;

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
  { One emulated Commodore 900 with a hi-res screen, a keyboard, a hard
    disk and a floppy, driven the way a person would drive it. The methods
    type lines, watch what comes back, and give up with a clear message
    when an answer does not come in time.

    Time is always counted in emulated CPU steps, never in seconds, so a
    run takes the same course on a fast and on a slow computer. }
  TSession = class(TObject)
  public
    Cpu: TCore;  { the Z8001, with its registers and main memory }
    Board: TBoard;  { the machine around the CPU; Step runs one instruction }
    Console: array of Byte;  { text caught from the shell's write calls, see TapStep }
    Kbd: TZ8036CIO;  { the CIO chip that receives the key presses }
    Hdc: THardDiskController;  { the disk card: both media live in its memory }
    Verbose: Boolean;  { also log each typed line and each swapped disk }
    LineMark: LongInt;  { console length when the last TypeLine began }
    constructor Create(const ARomLo, ARomHi, AHdPath, AFloppyPath: string;
      AVerbose: Boolean);
    procedure TapStep;  { one step, listening to the shell's output }
    procedure Run(N: LongWord);  { N steps }
    procedure BootToShell;  { from power-on to the first '# ' prompt }
    procedure TypeLine(const S: string);  { type one line and press Enter }
    function WaitFor(const Needle, What: string; Budget: Int64 = -1): string;
    function WaitScreen(const Needle, What: string): string;
    function RamContains(const Sub: string): Boolean;  { is this text in memory? }
    function EchoSince(Mark: LongInt): string;  { console text from Mark on }
    function TailText(N: LongInt): string;  { the last N console characters }
    procedure InsertHardDisk(Blocks: LongInt);  { put in an empty hard disk }
    function CmdLogText(N: LongInt): string;  { the last N disk commands }
  end;

var
  VerboseFlag: Boolean = False;  { set by --verbose }

var
  GSess: TSession = nil;  { live session, its hd is flushed by Die }
  GHdOut: string = '';

{ Print a message, save the hard disk when a session is running, and stop
  with exit code 1. }
procedure Die(const Msg: string);
var
  Fs: TFileStream;
begin
  WriteLn('mkgames: ', Msg);
  { leave the hard disk behind even on failure: the build logs on it
    are what tools/games_report.py reads }
  if (GHdOut <> '') and (GSess <> nil) then
  if Length(GSess.Hdc.Hd.Image) > 0 then
  begin
    Fs := TFileStream.Create(GHdOut, fmCreate);
    try
      Fs.WriteBuffer(GSess.Hdc.Hd.Image[0], Length(GSess.Hdc.Hd.Image));
    finally
      Fs.Free;
    end;
    WriteLn('mkgames: hd medium flushed to ', GHdOut, ' after the failure');
  end;
  Halt(1);
end;

{ The help text, then exit code 2 (bad command line). }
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
    { The codes follow the position of the key on the keyboard, row by row,
      and not the letter: digits first, then the row of Q, of A and of Z.
      They are the codes of the IBM PC keyboard. }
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
    #13: Result := $1C;  { Enter }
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
    ' ': Result := $39;  { the space bar }
  else
    Result := -1;
  end;
end;

{ FNV-1a hash (32 bit) of the first N bytes of memory. The boot trace
  prints it, so two runs, or this emulator and the Python one, can be
  compared by a single number at the same step. }
function RamHash(Mem: PByteArray; N: LongWord): LongWord;
var
  I: LongWord;
  H: LongWord;
begin
  H := $811C9DC5;  { the start value that FNV prescribes }
  for I := 0 to N - 1 do
    H := (H xor Mem^[I]) * $01000193;  { the FNV prime; the product wraps at 32 bits }
  Result := H;
end;

{ Write N bytes from memory to a file, for study after a failure. }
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

{ Read a whole file into a byte array. }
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
  MakeMachine('hires', Cpu, Board, AHdPath, AFloppyPath, ARomLo, ARomHi, 1024);  { 1024 = KB of main memory }
  Kbd := TZ8036CIO(Board.Keyboard);
  Hdc := THardDiskController(Board.Hdc);
  if Kbd = nil then
    Die('keyboard CIO not attached');
  if Hdc = nil then
    Die('PDMAC card not attached');
end;

{ Search all of memory for a text. It is slow and used only in error
  messages. }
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

{ Run one instruction. When that step is about to carry out the system call
  write (number 4) made by a user program, keep a copy of a byte of what is
  being written. Trap request 3 is the SC instruction, and the low byte of
  its opcode is the number of the system call. The shell writes its prompt
  one character at a time, and the character is then in the low byte of
  register R12.

  Programs that write whole blocks (ls, wc, most games) do not show up here
  in full. Their text has to be read from the screen, see WaitScreen. }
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

{ Run N instructions. }
procedure TSession.Run(N: LongWord);
var
  I: LongWord;
begin
  for I := 1 to N do
    TapStep;
end;

{ Boot from the floppy and return when the kernel sleeps with the root
  shell prompt on the screen. Any other result ends the program with as
  much information as can be collected. }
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
    { Count how long the program counter has stood still. }
    if Cpu.Pc = LastPc then
      Inc(Same)
    else
    begin
      LastPc := Cpu.Pc;
      Same := 0;
    end;
    { A sign of life in the log every half million steps. }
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

{ Type a line and press Enter. Each key is pressed, then the machine runs
  until the kernel has fetched the code from the keyboard chip, then a
  little longer so that the kernel can act on it. Pressing the next key too
  soon would lose it. }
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
    { Press the key and run until the CIO reports that the code has been
      read. }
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

{ The console text written since position Mark. }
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

{ The last N characters of the console text, for messages. }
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

{ Run until Needle appears in the console text, and return the text that
  came in the meantime. What names the thing being waited for in the error
  message. Budget is the largest number of steps to wait; without it
  PROMPT_TIMEOUT applies. }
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
    { A compile can run for a billion steps: show that it still lives. }
    if (N mod 50000000) = 0 then
      WriteLn('  [wait] ', What, ' ... ', N, ' steps');
    Len := Length(Console);
    { Searching is only worth the time when something new was written. }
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

{ Run until Needle can be read on the screen. The emulator recognises the
  characters in the picture by comparing them with the kernel's own font.
  Return the whole screen as text. }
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

{ The last N commands that the disk card received, as one line: drive,
  operation code, first block, number of blocks and memory address. It
  tells in an error message what the kernel was last busy with. }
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

{ Replace the hard disk with an empty one of the given size. }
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
  { The boot floppy starts a shell without a login. Starting getty by hand
    gives the normal login prompt. }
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

{ Replace the hard disk with the contents of an image file while the
  machine runs. A block has 512 bytes, so any other length means a damaged
  file. }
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

{ Take the floppy out and put the disk image Path in; an empty Path leaves
  the drive empty. }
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

{ Print everything known about the present state under a heading: the last
  console text, the screen as text and the last disk commands. }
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

{ Save the hard disk. The emulator keeps the disk in memory, so without
  this step nothing that Coherent wrote would survive. }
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

{ Create a disk image of Blocks blocks filled with zeros. }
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

{ The last N console bytes in readable form: a line end becomes '|' and
  everything that cannot be printed becomes '.'. }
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

{ Run until Needle can be read on the screen, at most Budget steps. The
  screen is looked at once per million steps, because reading it costs far
  more time than running the machine. }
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

{ Start from the hard disk and wait for Needle on the screen. First run far
  enough for the kernel to be in memory, then find its font there (near the
  address 0A3AE6), because the screen can only be read with that font. }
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

{ ------------------------------------------------------- script runner }

{ Split a script line at its first space: return the command word and put
  the remainder in Rest. }
function SplitFirst(const S: string; out Rest: string): string;
var
  P: Integer;
begin
  P := Pos(' ', S);
  if P = 0 then
  begin
    Result := S;
    Rest := '';
  end
  else
  begin
    Result := Copy(S, 1, P - 1);
    Rest := Copy(S, P + 1, Length(S));
  end;
end;

{ Wait for Needle on the screen; False when it did not come in time. }
function LookScreen(S: TSession; const Needle: string; Budget: Int64): Boolean;
var
  N: Int64;
begin
  { like WaitScreenBudget, but a miss is reported, not fatal }
  N := 0;
  while N < Budget do
  begin
    S.Run(1000000);
    Inc(N, 1000000);
    if Pos(Needle, THiResConsole(S.Board.Video).KernelText) > 0 then
      Exit(True);
  end;
  Result := False;
end;

{ Append the screen as text to screens.txt under the heading Tag. }
procedure SaveScreen(S: TSession; const Tag: string);
var
  F: TextFile;
begin
  { screens.txt collects every scripted dump; the workflow posts it }
  AssignFile(F, 'screens.txt');
  if FileExists('screens.txt') then
    Append(F)
  else
    Rewrite(F);
  WriteLn(F, '----- ', Tag);
  WriteLn(F, THiResConsole(S.Board.Video).KernelText);
  CloseFile(F);
end;

function EstCycles(Op, W2: Word): LongInt;
var
  M: TMnem;
  Md: Integer;
  N: Integer;
begin
  M := TMnem(OpMnem[Op]);
  Md := Op shr 14;
  case M of
    mnLd, mnLdb, mnAdd, mnAddb, mnSub, mnSubb, mnCp, mnCpb, mnAnd, mnAndb,
    mnOr, mnOrb, mnXor, mnXorb, mnAdc, mnAdcb, mnSbc, mnSbcb, mnTest, mnTestb:
      { In each group the time depends on where the operand is: in a
        register, at an address in a register, or at an address in the
        instruction. }
      case Md of 2: Result := 4; 0: Result := 7; else Result := 12; end;
    mnLdl, mnAddl, mnSubl, mnCpl, mnTestl:
      case Md of 2: Result := 8; 0: Result := 14; else Result := 17; end;
    mnInc, mnIncb, mnDec, mnDecb:
      case Md of 2: Result := 4; 0: Result := 11; else Result := 14; end;
    mnClr, mnClrb, mnNeg, mnNegb, mnCom, mnComb:
      case Md of 2: Result := 7; 0: Result := 12; else Result := 15; end;
    mnBit, mnBitb, mnSet, mnSetb, mnRes, mnResb:
      case Md of 2: Result := 4; 0: Result := 11; else Result := 14; end;
    mnLdk, mnTcc, mnTccb, mnNop, mnSetflg, mnResflg, mnComflg: Result := 5;
    mnEx, mnExb: Result := 6;
    mnExts, mnExtsb, mnExtsl: Result := 11;
    mnJr: Result := 6;
    mnDjnz, mnDbjnz: Result := 11;
    mnJp: Result := 10;
    mnCall: Result := 20;
    mnCalr: Result := 15;
    mnRet: Result := 13;
    mnIret: Result := 16;
    mnSc: Result := 39;
    mnPush: Result := 11;
    mnPushl: Result := 14;
    mnPop: Result := 12;
    mnPopl: Result := 14;
    mnLdm: Result := 14 + 3 * (((W2 and $F)) + 1);
    mnLda, mnLdar: Result := 15;
    mnLdr, mnLdrb, mnLdrl: Result := 14;
    mnMult: Result := 70;
    mnMultl: Result := 282;
    mnDiv: Result := 107;
    mnDivl: Result := 744;
    mnSla, mnSlab, mnSll, mnSllb, mnSlal, mnSlll:
      begin
        { A shift takes time for each bit. The count is in the second word,
          negative for a shift to the right. }
        N := SmallInt(W2);
        if N < 0 then N := -N;
        if N > 32 then N := 32;
        Result := 13 + 3 * N;
      end;
    mnSda, mnSdab, mnSdal, mnSdl, mnSdlb, mnSdll: Result := 30;
    mnRl, mnRlb, mnRr, mnRrb, mnRlc, mnRlcb, mnRrc, mnRrcb: Result := 7;
    mnLdi, mnLdib, mnLdd, mnLddb: Result := 9;   { per element of LDIR }
    mnCpi, mnCpib, mnCpd, mnCpdb, mnCpir, mnCpirb, mnCpdr, mnCpdrb: Result := 11;
    mnIn, mnInb, mnOut, mnOutb, mnSin, mnSinb, mnSout, mnSoutb: Result := 12;
    mnLdctl, mnLdctlb, mnDi, mnEi: Result := 7;
    mnLdps: Result := 16;
  else
    Result := 8;
  end;
end;

var
  KeyGap: LongInt = 200000;  { set by the script command gap }

{ Save the whole screen as a picture. PBM in its binary form has a short
  text header and then one bit per pixel, 128 bytes for a line of 1024
  pixels, which is also the layout of the screen memory. }
procedure DumpPbm(S: TSession; const Name: string);
var
  Fs: TFileStream;
  H: string;
begin
  H := 'P4' + #10 + '1024 800' + #10;
  Fs := TFileStream.Create(Name, fmCreate);
  try
    Fs.WriteBuffer(H[1], Length(H));
    Fs.WriteBuffer(THiResConsole(S.Board.Video).Vram^, 1024 * 800 div 8);
  finally
    Fs.Free;
  end;
  WriteLn('  pbm: ', Name);
end;

{ Print the 64 segment descriptors of the first MMU: where each segment
  lies in memory, how long it is, and its access rights. }
procedure DumpMmu(S: TSession);
var
  I, J: Integer;
  M: TZ8010;
begin
  for J := 0 to High(S.Board.Mmus) do
  begin
    M := S.Board.Mmus[J].Mmu;
    WriteLn('  MMU ', S.Board.Mmus[J].Name, ' mode=', IntToHex(M.Mode, 2));
    for I := 0 to 63 do
      WriteLn('  SEG ', IntToHex(I, 2), ' base=', IntToHex(M.Desc[I].Base, 4),
        ' limit=', IntToHex(M.Desc[I].Limit, 2), ' attr=',
        IntToHex(M.Desc[I].Attr, 2));
    if J = 0 then Break;
  end;
end;

{ Print N bytes of main memory from address A in hexadecimal, 16 per line. }
procedure Peek(S: TSession; A, N: LongWord);
var
  I: LongWord;
  L: string;
begin
  L := '';
  for I := 0 to N - 1 do
  begin
    if (I mod 16) = 0 then
    begin
      if L <> '' then WriteLn(L);
      L := '  ' + IntToHex(A + I, 6) + ':';
    end;
    L := L + ' ' + IntToHex(S.Cpu.Mem^[A + I], 2);
  end;
  WriteLn(L);
end;

{ estimated cycles; per-16-byte-pc user buckets (top 25), kernel as SYS }
{ Run at most Budget steps and add up the estimated cycles, for each place
  in the user program and for the kernel as a whole. With UntilPrompt, stop
  when the shell shows its prompt again. }
procedure Cyc(S: TSession; Budget: Int64; UntilPrompt: Boolean);
var
  Hits: TStringList;
  T, CycU, CycS, StU, StS: Int64;
  SavePc: LongWord;
  Op1, Op2: Word;
  C1: LongInt;
  K: string;
  Idx, I, Best: Integer;
  Mark, J, L0: LongInt;
begin
  Hits := TStringList.Create;
  { The list maps an address, as text, to its cycles. The number is stored
    in the place meant for an object pointer, which saves a class of its
    own. }
  Hits.Sorted := True;
  Hits.Duplicates := dupIgnore;
  T := 0; CycU := 0; CycS := 0; StU := 0; StS := 0;
  Mark := S.LineMark;
  L0 := Length(S.Console);
  while T < Budget do
  begin
    Inc(T);
    if S.Cpu.Halt then
    begin
      S.TapStep;
      Continue;
    end;
    { Read the next two words of the program without executing them, and
      put the program counter back. The reading fails when the memory
      management refuses it; then the instruction counts with the default
      cost. }
    SavePc := S.Cpu.Pc;
    try
      Op1 := S.Cpu.FetchW;
      Op2 := S.Cpu.FetchW;
    except
      Op1 := 0; Op2 := 0;
    end;
    S.Cpu.Pc := SavePc;
    C1 := EstCycles(Op1, Op2);
    if S.Cpu.SysMode then
    begin
      Inc(CycS, C1); Inc(StS);
      K := 'SYS';
    end
    else
    begin
      Inc(CycU, C1); Inc(StU);
      K := IntToHex(SavePc and $FFFFFFF0, 8);  { 16 bytes share a counter }
    end;
    Idx := Hits.IndexOf(K);
    if Idx < 0 then
      Idx := Hits.AddObject(K, TObject(PtrInt(0)));
    Hits.Objects[Idx] := TObject(PtrInt(Hits.Objects[Idx]) + C1);
    S.TapStep;
    { Look for '# ' only in what was written since the last look, and one
      character before it, because the two characters can arrive
      separately. Nothing before the last typed line counts. }
    if UntilPrompt and (Length(S.Console) <> L0) then
    begin
      J := L0 - 1;
      if J < Mark then J := Mark;
      L0 := Length(S.Console);
      while J < L0 - 1 do
      begin
        if (S.Console[J] = Ord('#')) and (S.Console[J + 1] = Ord(' ')) then
          Break;
        Inc(J);
      end;
      if J < L0 - 1 then
        Break;
    end;
  end;
  { top 25 buckets }
  { Print the largest counter, set it to zero and look for the next one. }
  for I := 1 to 400 do
  begin
    Best := -1;
    for Idx := 0 to Hits.Count - 1 do
      if Best < 0 then
        Best := Idx
      else if PtrInt(Hits.Objects[Idx]) > PtrInt(Hits.Objects[Best]) then
        Best := Idx;
    if Best < 0 then Break;
    if PtrInt(Hits.Objects[Best]) <= 0 then Break;
    WriteLn('  CYC ', Hits[Best], ' ', PtrInt(Hits.Objects[Best]));
    Hits.Objects[Best] := TObject(PtrInt(0));
  end;
  WriteLn('  CYCTOTAL steps ', T, ' user steps ', StU, ' cycles ', CycU,
    ' sys steps ', StS, ' cycles ', CycS, ' total ', CycU + CycS);
  Hits.Free;
end;

{ Press each key without Enter, then run KeyGap steps. }
procedure PressKeys(S: TSession; const Arg: string);
var
  P: Integer;
  T: Int64;
begin
  for P := 1 to Length(Arg) do
  begin
    if Arg[P] = '~' then
      S.Kbd.Press(Char(ScanCode(' ')))
    else
      S.Kbd.Press(Char(ScanCode(Arg[P])));
    T := 0;
    repeat
      S.TapStep;
      Inc(T);
    until (not S.Kbd.KeyPending) or (T >= CONSUME_STEPS);
    S.Run(KeyGap);
  end;
end;

{ Carry out the session script, one command per line. The commands are
  described at the top of this file. A line that is wrong, or a wait that
  fails, ends the program. }
procedure RunScript(var S: TSession; const Path, OutPath: string);
var
  L: TStringList;
  I, P: Integer;
  Line, Cmd, Arg, Needle: string;
  Budget: Int64;
  T0: QWord;
begin
  L := TStringList.Create;
  try
    L.LoadFromFile(Path);
    for I := 0 to L.Count - 1 do
    begin
      Line := TrimRight(L[I]);
      if (Line = '') or (Line[1] = '#') then
        Continue;
      Cmd := SplitFirst(Line, Arg);  { the word, and the rest of the line }
      T0 := GetTickCount64;  { real time, for the verbose log only }
      if Cmd = 'floppy' then
        SwapFloppy(S, Arg)
      else if Cmd = 'type' then
        S.TypeLine(Arg)
      else if Cmd = 'key' then
      begin
        { key: TypeLine moves the mark that separates old output from new.
          Put it back, so that a prompt which has already arrived still
          counts. }
        P := S.LineMark;
        S.TypeLine(Arg);
        S.LineMark := P;
      end
      else if Cmd = 'prompt' then
      begin
        if Arg = '' then
          Budget := PROMPT_TIMEOUT
        else
          Budget := StrToInt64(Arg);
        S.WaitFor('# ', 'line ' + IntToStr(I + 1) + ' prompt', Budget);
      end
      else if (Cmd = 'screen') or (Cmd = 'look') then
      begin
        { NEEDLE may contain spaces, so the budget is what follows the last
          space. }
        P := Length(Arg);
        while (P > 0) and (Arg[P] <> ' ') do
          Dec(P);
        if P = 0 then
          Die('script line ' + IntToStr(I + 1) + ': screen NEEDLE BUDGET');
        Needle := Copy(Arg, 1, P - 1);
        Budget := StrToInt64(Copy(Arg, P + 1, Length(Arg)));
        if Cmd = 'screen' then
          WaitScreenBudget(S, Needle, 'line ' + IntToStr(I + 1) + ' screen ''' +
            Needle + '''', Budget)
        else if not LookScreen(S, Needle, Budget) then
          WriteLn('  [look] line ', I + 1, ': ''', Needle, ''' not seen in ',
            Budget, ' steps (continuing)');
      end
      else if Cmd = 'run' then
        S.Run(StrToInt64(Arg))
      else if Cmd = 'dump' then
      begin
        DumpScreen(S, Arg);
        SaveScreen(S, Arg);
      end
      else if Cmd = 'flush' then
      begin
        if Arg = '' then
          FlushHd(S, OutPath)
        else
          FlushHd(S, Arg);
      end
      else if Cmd = 'mark' then
        WriteLn('=== ', Arg)
      else if Cmd = 'keys' then
        PressKeys(S, Arg)
      else if Cmd = 'gap' then
        KeyGap := StrToInt(Arg)
      else if Cmd = 'pbm' then
        DumpPbm(S, Arg)
      else if Cmd = 'mmu' then
        DumpMmu(S)
      else if Cmd = 'peek' then
      begin
        P := Pos(' ', Arg);
        Peek(S, StrToInt('$' + Copy(Arg, 1, P - 1)),
          StrToInt(Copy(Arg, P + 1, Length(Arg))));
      end
      else if Cmd = 'cyc' then
        Cyc(S, StrToInt64(Arg), False)
      else if Cmd = 'cycprompt' then
        Cyc(S, StrToInt64(Arg), True)
      else
        Die('script line ' + IntToStr(I + 1) + ': unknown command ' + Cmd);
      if S.Verbose then
        WriteLn('  [script ', I + 1, '] ', Line, '  (',
          (GetTickCount64 - T0) div 1000, ' s)');
    end;
  finally
    L.Free;
  end;
end;

var
  ScriptPath, OutPath, RomLo, RomHi, Vol1, Vol2, Vol3, FromHd, Vol1Hd: string;
  S: TSession;
  Blocks: LongInt;
  I: Integer;

begin
  { The files that every run needs: the two halves of the boot ROM, and the
    three Coherent floppies (Vol1 for the hi-res screen). }
  RomLo := 'assets/roms/EPROM_C_900_boot-L_V_1.0.bin';
  RomHi := 'assets/roms/EPROM_C_900_boot-H_V_1.0.bin';
  Vol1 := 'assets/Coherent.0.7.3.Vol1.Hi.Res.bin';
  Vol2 := 'assets/Coherent.0.7.3.Vol2.bin';
  Vol3 := 'assets/Coherent.0.7.3.Vol3.bin';
  Blocks := 41616; { ST225 geometry 612x4x17 (default sidecar) = 21MB }
  FromHd := '';
  Vol1Hd := '';
  if ParamCount < 2 then
  begin
    WriteLn('usage: farrun SCRIPT OUT_HD [--verbose] [--from-hd IMG]');
    Halt(2);
  end;
  ScriptPath := ParamStr(1);
  OutPath := ParamStr(2);
  for I := 3 to ParamCount do
    if (ParamStr(I) = '--from-hd') and (I < ParamCount) then
      FromHd := ParamStr(I + 1)
    else if (ParamStr(I) = '--vol1-hd') and (I < ParamCount) then
      Vol1Hd := ParamStr(I + 1);
  if FindCmdLineSwitch('verbose') then
    VerboseFlag := True;
  if not FileExists(RomLo) then
    Die('boot EPROM (low) not found - run tools/fetch_roms.sh');
  if not FileExists(RomHi) then
    Die('boot EPROM (high) not found');
  if not FileExists(ScriptPath) then
    Die('session script not found: ' + ScriptPath);

  { There are three ways to a running system: from the Vol1 floppy, which
    is quick but has no compiler; by a complete installation from the three
    floppies; or from a hard disk which an earlier run installed. }
  if Vol1Hd <> '' then
  begin
    WriteLn('[1] Vol1 session (root on floppy), hd = ', Vol1Hd);
    S := TSession.Create(RomLo, RomHi, Vol1Hd, Vol1, VerboseFlag);
    S.BootToShell;
    LoginRoot(S);
  end
  else if FromHd = '' then
  begin
    if not FileExists(Vol1) then
      Die('Vol1 image not found: ' + Vol1);
    if not FileExists(Vol2) then
      Die('Vol2 image not found: ' + Vol2);
    if not FileExists(Vol3) then
      Die('Vol3 image not found: ' + Vol3);
    WriteLn('[1] SESSION A - boot Vol1 (rootdev=floppy) and run the real build');
    MakeBlankFile('blank-hd.img', Blocks);
    S := TSession.Create(RomLo, RomHi, 'blank-hd.img', Vol1, VerboseFlag);
    S.BootToShell;
    LoginRoot(S);
    { build is Coherent's own installation program. It asks for
      confirmation before it erases the hard disk; Enter says yes. Then it
      tests the disk for bad blocks, makes the file system, copies the root
      floppy and asks for a reset. }
    S.TypeLine('build');
    S.WaitScreen('destroy all data', 'the build warning');
    S.TypeLine('');
    WaitScreenBudget(S, 'Hit the reset key',
      'the bad-block check and mkfs', 2000000000);
    FlushHd(S, 'build-hd.img');
    WriteLn('[2] SESSION B - reboot from the built hard disk, feed Vol2 + Vol3');
    S.Free;
    S := TSession.Create(RomLo, RomHi, 'build-hd.img', '', VerboseFlag);
    BootToPrompt(S, 'Insert volume 2', 'the hd boot and build resume');
    SwapFloppy(S, Vol2);
    S.TypeLine('');
    WaitScreenBudget(S, 'Insert volume 3', 'the Vol2 read', 3000000000);
    SwapFloppy(S, Vol3);
    S.TypeLine('');
    S.WaitFor('# ', 'the Vol3 read and build completion', 3000000000);
    { Keep the freshly installed system, so that the next run can use it
      with --from-hd and skip the installation. }
    FlushHd(S, 'devsys-hd.img');
  end
  else
  begin
    WriteLn('[1] booting the prebuilt dev system ', FromHd);
    S := TSession.Create(RomLo, RomHi, FromHd, '', VerboseFlag);
    BootToPrompt(S, '# ', 'the hd boot to the root shell');
  end;
  DumpScreen(S, 'devsys');
  WriteLn('[3] running session script ', ScriptPath);
  { From here on a failure also saves the hard disk, see Die. }
  GSess := S;
  GHdOut := OutPath;
  RunScript(S, ScriptPath, OutPath);
  WriteLn('done');
end.

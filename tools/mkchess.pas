{$mode objfpc}{$H+}{$B+}
program mkchess;

{ Chess gate: build, test and play-test own/chess900/chess.c (Commodore_900_software) on
  real Coherent 0.7.3. Derived from tools/mkgemmouse.pas (same
  session/typing machinery and the same real Coherent `build` of a
  hi-res dev system). After the build it mounts the sources floppy,
  compiles chess.c with Coherent's OWN cc, then:
    - chess -t       self-test (perft on five positions + mate in one)
    - chess -p 3 1   perft 3 from the start position (8902)
    - chess -b 1 20  2000-node search; the line must equal the host
                     build's (proves the 16-bit build searches exactly
                     like the host one); pass it with --bench
    - chess          the game: typed moves, the computer's replies,
                     cursor keys, then q; the hi-res bitmap is dumped
                     as PBM after each step
    - chess -s 20    20 emulated seconds of search: nodes per second
                     on the C900 (reported, not gated)

  usage: mkchess SRC_FLOPPY [--verbose] [--bench "bestmove ..."] }

{ House conventions: [C]/[S]/[TBD] evidence marks; the typing
  protocol and the live space scan-code check below come from the
  proven 5c login suite in this repo (kept verbatim from
  mkcoherent.pas). }



uses
  SysUtils, Classes, C900P.Cpu.K, C900P.Cpu, C900P.Board, C900P.Machine,
  C900P.Cio, C900P.Scc, C900P.Hdc, C900P.Video.Hires;

const
  { sources come from telperion2025/Commodore_900_software own/chess900 }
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

{ Print a message and stop with exit code 1. }
procedure Die(const Msg: string);
begin
  WriteLn('mkcoherent: ', Msg);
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
  WriteLn('  screen dumped: ', Name);
end;

{ print a dumped screen into the log as base64 (artifact storage is not
  reachable from every reviewer's sandbox; the job log is) }
function B64(const Raw: string): string;
const
  A = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';  { the 64 digits }
var
  I, N, V: LongInt;
begin
  Result := '';
  I := 1;
  N := Length(Raw);
  while I <= N do
  begin
    { Three bytes give 24 bits, and those give four digits of 6 bits.
      Digits for which no byte is left become '='. }
    V := Ord(Raw[I]) shl 16;
    if I + 1 <= N then V := V or (Ord(Raw[I + 1]) shl 8);
    if I + 2 <= N then V := V or Ord(Raw[I + 2]);
    Result := Result + A[((V shr 18) and 63) + 1] + A[((V shr 12) and 63) + 1];
    if I + 1 <= N then Result := Result + A[((V shr 6) and 63) + 1] else Result := Result + '=';
    if I + 2 <= N then Result := Result + A[(V and 63) + 1] else Result := Result + '=';
    Inc(I, 3);
  end;
end;

{ Print a picture file into the log as base64 lines between PBM-BEGIN and
  PBM-END. }
procedure LogPbm(const Name: string);
var
  Fs: TFileStream;
  Raw, Enc: string;
  I: LongInt;
begin
  Fs := TFileStream.Create(Name, fmOpenRead);
  try
    SetLength(Raw, Fs.Size);
    if Fs.Size > 0 then
      Fs.ReadBuffer(Raw[1], Fs.Size);
  finally
    Fs.Free;
  end;
  Enc := B64(Raw);
  WriteLn('PBM-BEGIN ', Name);
  I := 1;
  while I <= Length(Enc) do
  begin
    WriteLn('PBM ', Copy(Enc, I, 200));
    Inc(I, 200);
  end;
  WriteLn('PBM-END ', Name);
end;

{ like WaitScreenBudget, but reports instead of dying }
{ True as soon as Needle can be read on the screen, False after Budget
  steps. }
function WaitScreenSoft(S: TSession; const Needle: string;
  Budget: Int64): Boolean;
var
  N: Int64;
begin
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

{ The text from the last Needle on the screen to the end of its line, or
  nothing when it is not there. }
function ScreenLine(S: TSession; const Needle: string): string;
var
  T: string;
  P, E: LongInt;
begin
  T := THiResConsole(S.Board.Video).KernelText;
  { the LAST occurrence: earlier commands may have printed the same tag }
  P := 0;
  E := Pos(Needle, T);
  while E > 0 do
  begin
    P := P + E;
    E := Pos(Needle, Copy(T, P + 1, Length(T)));
  end;
  if P = 0 then
    Exit('');
  E := P;
  while (E <= Length(T)) and (T[E] <> #10) and (T[E] <> #13) do
    Inc(E);
  Result := Trim(Copy(T, P, E - P));
end;

{ run one command; it must print Needle and give the prompt back }
procedure Probe(S: TSession; const Cmd, Needle: string);
begin
  S.TypeLine(Cmd);
  if WaitScreenSoft(S, Needle, 400000000) then
    WriteLn('  PROBE ok: ', Cmd, ' -> ', ScreenLine(S, Needle))
  else
  begin
    DumpScreen(S, 'PROBE-' + Cmd);
    Die('probe failed: ' + Cmd + ' never printed "' + Needle + '"');
  end;
  S.WaitFor('# ', Cmd + ' exit', 400000000);
end;

{ PC histogram of a 3000-node search: where the C900 spends its time }
procedure ProfileSearch(S: TSession);
const
  NB = 1 shl 20;  { number of counters, one per 8 bytes of address }
var
  Hist: array of LongInt;
  I, J, K, Best, Total: LongInt;
  Pc: LongWord;
  N: Int64;
begin
  SetLength(Hist, NB);
  for I := 0 to NB - 1 do
    Hist[I] := 0;
  { chess -a prints the addresses of its functions, with which the numbers
    below can be read. }
  S.TypeLine('chess -a');
  S.WaitFor('# ', 'chess -a', 400000000);
  WriteLn('  function addresses:');
  WriteLn(THiResConsole(S.Board.Video).KernelText);
  S.TypeLine('chess -b 1 30');
  N := 0;
  Total := 0;
  while N < 60000000 do
  begin
    { Take a sample every 31 steps. 31 is a prime number, so the samples do
      not fall in step with a loop. }
    S.Run(31);
    Inc(N, 31);
    Pc := S.Cpu.Pc;
    I := (Pc shr 3) and (NB - 1);  { which counter }
    Inc(Hist[I]);
    Inc(Total);
  end;
  S.WaitFor('# ', 'chess -b 1 30 (profile)', 400000000);
  WriteLn('  PC profile, ', Total, ' samples (8-byte buckets, pc = seg<<16|off):');
  { Print the largest counter, set it to zero and look for the next one. }
  for K := 1 to 80 do
  begin
    Best := 0;
    for J := 1 to NB - 1 do
      if Hist[J] > Hist[Best] then
        Best := J;
    if Hist[Best] = 0 then
      Break;
    WriteLn('  PROF ', IntToHex(LongWord(Best) shl 3, 8), ' ', Hist[Best]);
    Hist[Best] := 0;
  end;
end;

var
  SrcPath, RomLo, RomHi, Vol1, Vol2, Vol3, Expect, Got: string;
  S: TSession;
  Blocks, I: LongInt;
  Fails: Integer;

begin
  { The files that every run needs: the two halves of the boot ROM, and the
    three Coherent floppies (Vol1 for the hi-res screen). }
  RomLo := 'assets/roms/EPROM_C_900_boot-L_V_1.0.bin';
  RomHi := 'assets/roms/EPROM_C_900_boot-H_V_1.0.bin';
  Vol1 := 'assets/Coherent.0.7.3.Vol1.Hi.Res.bin';
  Vol2 := 'assets/Coherent.0.7.3.Vol2.bin';
  Vol3 := 'assets/Coherent.0.7.3.Vol3.bin';
  Blocks := 41616; { ST225 geometry, as mksysdisk }
  Fails := 0;
  Expect := '';
  if ParamCount < 1 then
  begin
    WriteLn('usage: mkchess SRC_FLOPPY [--verbose] [--bench "bestmove ..."]');
    Halt(2);
  end;
  SrcPath := ParamStr(1);
  for I := 2 to ParamCount do
  begin
    if ParamStr(I) = '--verbose' then
      VerboseFlag := True;
    if (ParamStr(I) = '--bench') and (I < ParamCount) then
      Expect := ParamStr(I + 1);
  end;
  if not FileExists(RomLo) then
    Die('boot EPROM (low) not found - run tools/fetch_roms.sh');
  if not FileExists(Vol3) then
    Die('Vol3 image not found: ' + Vol3);
  if not FileExists(SrcPath) then
    Die('sources floppy not found: ' + SrcPath);

  { Session A runs from the floppy. The installation ends with the request
    to press the reset key. }
  WriteLn('[1] SESSION A - boot Vol1 and run the real build');
  MakeBlankFile('blank-hd.img', Blocks);
  S := TSession.Create(RomLo, RomHi, 'blank-hd.img', Vol1, VerboseFlag);
  S.BootToShell;
  LoginRoot(S);
  { build is Coherent's own installation program. It asks for confirmation
    before it erases the hard disk; Enter says yes. Then it tests the disk
    for bad blocks, makes the file system, copies the root floppy and asks
    for a reset. }
  S.TypeLine('build');
  S.WaitScreen('destroy all data', 'the build warning');
  S.TypeLine('');
  WaitScreenBudget(S, 'Hit the reset key',
    'the bad-block check and mkfs', 2000000000);
  FlushHd(S, 'build-hd.img');

  WriteLn('[2] SESSION B - reboot from the built hard disk, feed Vol2/Vol3');
  S.Free;
  { Session B is that reset: a new machine with the same hard disk and no
    floppy, so the boot ROM starts from the hard disk. The installation
    goes on by itself and asks for the other two floppies. }
  S := TSession.Create(RomLo, RomHi, 'build-hd.img', '', VerboseFlag);
  BootToPrompt(S, 'Insert volume 2', 'the hd boot and build resume');
  SwapFloppy(S, Vol2);
  S.TypeLine('');
  WaitScreenBudget(S, 'Insert volume 3', 'the Vol2 read', 3000000000);
  SwapFloppy(S, Vol3);
  S.TypeLine('');
  S.WaitFor('# ', 'the Vol3 read and build completion', 3000000000);

  WriteLn('[3] compile chess.c with Coherent cc');
  SwapFloppy(S, SrcPath);
  S.TypeLine('/etc/mount /dev/fd1 /f0');
  S.WaitFor('# ', 'the mount of the sources floppy', 100000000);
  S.TypeLine('cd /f0');
  S.WaitFor('# ', 'cd /f0', 200000000);
  S.TypeLine('ls -l');
  S.WaitFor('# ', 'ls -l', 200000000);
  DumpScreen(S, 'C-ls');
  { -i: separate instruction and data spaces (64 KB each); without it
    code + data + bss + stack share one 64 KB segment and the game's
    tables run past its end }
  S.TypeLine('cc -i chess.c');
  S.WaitFor('# ', 'the Coherent cc compile of chess.c', CC_TIMEOUT);
  DumpScreen(S, 'C-cc');
  S.TypeLine('mv l.out /bin/chess');
  S.WaitFor('# ', 'mv l.out', 200000000);
  { Coherent's cc writes l.out only when the compilation succeeded. When mv
    cannot find the file, stop here, with the messages of cc still on the
    screen. }
  if Pos('mv: l.out', THiResConsole(S.Board.Video).KernelText) > 0 then
  begin
    DumpScreen(S, 'FAIL-cc');
    Die('cc chess.c produced no l.out (see the cc output above)');
  end;
  S.TypeLine('size /bin/chess');
  S.WaitFor('# ', 'size', 200000000);
  DumpScreen(S, 'C-size');

  { The search first proves itself on known numbers. "perft N" counts all
    sequences of N moves from a position; the right counts are well known
    and show any mistake in the rules of movement. }
  WriteLn('[4] engine gates inside Coherent');
  Probe(S, 'chess -v', 'pipe check');
  Probe(S, 'chess -p 1 1', 'perft 1 1 = 20');
  Probe(S, 'chess -p 2 1', 'perft 1 2 = 400');
  Probe(S, 'chess -p 2 2', 'perft 2 2 = 2039');
  Probe(S, 'chess -b 1 1', ' secs ');
  S.TypeLine('chess -t');
  if WaitScreenSoft(S, 'selftest ok', 3000000000) then
    WriteLn('  PASS: chess -t (selftest ok)')
  else
  begin
    DumpScreen(S, 'FAIL-selftest');
    WriteLn('  FAIL: chess -t');
    Inc(Fails);
  end;
  S.WaitFor('# ', 'chess -t exit', 200000000);
  S.TypeLine('chess -p 3 1');
  if WaitScreenSoft(S, 'perft 1 3 = 8902', 3000000000) then
    WriteLn('  PASS: perft 1 3 = 8902')
  else
  begin
    DumpScreen(S, 'FAIL-perft');
    WriteLn('  FAIL: chess -p 3 1');
    Inc(Fails);
  end;
  S.WaitFor('# ', 'chess -p exit', 200000000);
  S.TypeLine('chess -b 1 20');
  { wait for the prompt (console tap, only output after this line
    counts): the screen still shows the -b 1 1 probe's line }
  S.WaitFor('# ', 'chess -b 1 20', 3000000000);
  if Pos('bestmove', ScreenLine(S, 'bestmove')) = 1 then
  begin
    Got := ScreenLine(S, 'bestmove');
    WriteLn('  C900 bench: ', Got);
    { The same program compiled on the host searched the same position. A
      different best move, value or node count would mean that some
      calculation comes out differently with the 16-bit integers of the
      C900. }
    if (Expect <> '') and (Pos(Expect, Got) <> 1) then
    begin
      WriteLn('  FAIL: bench differs from the host build: want "', Expect, '"');
      Inc(Fails);
    end
    else if Expect <> '' then
      WriteLn('  PASS: bench matches the host build');
  end
  else
  begin
    DumpScreen(S, 'FAIL-bench');
    WriteLn('  FAIL: chess -b 1 20 did not finish');
    Inc(Fails);
  end;

  WriteLn('[4b] profile');
  ProfileSearch(S);

  WriteLn('[5] play-test the game');
  S.TypeLine('chess');
  S.Run(80000000);
  DumpPbm(S, 'chess-0-start.pbm');
  { TypeLine presses Enter after the move. After each move, the machine
    runs long enough for the computer to answer. }
  S.TypeLine('e2e4');
  S.Run(150000000);
  DumpPbm(S, 'chess-1-e4.pbm');
  S.TypeLine('g1f3');
  S.Run(150000000);
  DumpPbm(S, 'chess-2-nf3.pbm');
  S.TypeLine('f1c4');
  S.Run(200000000);
  DumpPbm(S, 'chess-3-bc4.pbm');
  LogPbm('chess-3-bc4.pbm');
  { cursor: it starts on e2; k j j j walks it to b1, Space picks up
    the knight, i i l walks to c3, Space drops it there (Nc3) }
  S.TypeLine('kjjj ');
  S.Run(20000000);
  DumpPbm(S, 'chess-4-cursor.pbm');
  S.TypeLine('iil ');
  S.Run(200000000);
  DumpPbm(S, 'chess-5-nc3.pbm');
  LogPbm('chess-5-nc3.pbm');
  S.TypeLine('q');
  if WaitScreenSoft(S, 'Thanks for playing', 200000000) then
    WriteLn('  PASS: the game ran and quit cleanly')
  else
  begin
    DumpScreen(S, 'FAIL-quit');
    WriteLn('  FAIL: no "Thanks for playing" after q');
    Inc(Fails);
  end;
  S.WaitFor('# ', 'chess exit', 200000000);

  WriteLn('[6] speed on the C900 (20 emulated seconds of search)');
  S.TypeLine('chess -s 20');
  S.WaitFor('# ', 'chess -s 20', 2000000000);
  if True then
    WriteLn('  C900 speed: ', ScreenLine(S, 'bestmove'))
  else
  begin
    DumpScreen(S, 'speed');
    WriteLn('  NOTE: chess -s 20 did not report (emulated clock?)');
  end;

  if Fails > 0 then
    Die(IntToStr(Fails) + ' chess gate(s) failed');
  WriteLn('PASS: chess built by Coherent cc, gates green');
end.

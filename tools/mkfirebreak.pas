{$mode objfpc}{$H+}{$B+}
program mkfirebreak;

{ FIREBREAK gate (games campaign). Derived from tools/mkgemmouse.pas
  (same session/typing machinery and the same real Coherent `build` of
  a hi-res dev system from Vol1 Hi.Res + Vol2 + Vol3). After build it
  mounts the sources floppy, compiles firebreak.c with Coherent's OWN
  cc (separate I/D: cc -i), installs /bin/firebreak, then:
    1. runs the scripted benchmark (firebreak -d N) and reports the
       emulated steps per game frame;
    2. runs the game for real from the shell, drives the title screen,
       play and quit with scan-coded keys, dumping the hi-res bitmap
       (PBM plus a coarse ASCII render in the log) at each point;
    3. syncs and flushes the finished hard disk as a bootable image.

  usage: mkfirebreak SRC_FLOPPY OUT_HD_IMAGE [--verbose] }

uses
  SysUtils, Classes, C900P.Cpu.K, C900P.Cpu, C900P.Board, C900P.Machine,
  C900P.Cio, C900P.Scc, C900P.Hdc, C900P.Video.Hires;

const
  DEMO_FRAMES = 300;  { length of the measured demonstration }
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
const
  { The characters typed with Shift, and below them the keys that carry
    them on the C900 keyboard, in the same order. }
  SHIFTED   = '><|_&":!?()';
  SHIFTBASE = '.,\-7'';1/90';
var
  I, Code, N: LongInt;
  Ch, Base: Char;
  Shift: Boolean;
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
    Shift := False;
    Base := Ch;
    { Find out whether the character needs Shift, and which key it is on. }
    if Ch in ['A'..'Z'] then
    begin
      Shift := True;
      Base := Chr(Ord(Ch) + 32);
    end
    else if Pos(Ch, SHIFTED) > 0 then
    begin
      Shift := True;
      Base := SHIFTBASE[Pos(Ch, SHIFTED)];
    end;
    if Shift then
    begin
      { shifted keys: left Shift make, the base key, Shift break }
      Kbd.Press(Char($2A));
      N := 0;
      repeat TapStep; Inc(N); until (not Kbd.KeyPending) or (N >= CONSUME_STEPS);
      Run(SETTLE_STEPS);
      Kbd.Press(Char(ScanCode(Base)));
      N := 0;
      repeat TapStep; Inc(N); until (not Kbd.KeyPending) or (N >= CONSUME_STEPS);
      Run(SETTLE_STEPS);
      Kbd.Release(Char($2A));
      N := 0;
      repeat TapStep; Inc(N); until (not Kbd.KeyPending) or (N >= CONSUME_STEPS);
      Run(SETTLE_STEPS);
      Continue;
    end;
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
  Buf: array of Byte;
  I: LongInt;
  V: PByte;
begin
  { PBM 1 = black; the C900 bitmap's 1 = lit, so invert }
  H := 'P4' + #10 + '1024 800' + #10;
  SetLength(Buf, 1024 * 800 div 8);
  V := PByte(THiResConsole(S.Board.Video).Vram);
  for I := 0 to High(Buf) do
    Buf[I] := not V[I];
  Fs := TFileStream.Create(Name, fmCreate);
  try
    Fs.WriteBuffer(H[1], Length(H));
    Fs.WriteBuffer(Buf[0], Length(Buf));
  finally
    Fs.Free;
  end;
  WriteLn('  bitmap saved: ', Name);
end;

{ coarse render: one character per 8x16 pixel cell, by lit-pixel count }
procedure AsciiShot(S: TSession; const Tag: string);
const
  Ramp = ' .:-=+*#%@';  { from dark to bright }
var
  V: PByte;
  CX, CY, R, B, N: LongInt;
  Line: string;
begin
  V := PByte(THiResConsole(S.Board.Video).Vram);
  WriteLn('  [bitmap ', Tag, ']');
  for CY := 0 to 49 do
  begin
    Line := '  |';
    for CX := 0 to 127 do
    begin
      N := 0;
      for R := 0 to 15 do
      begin
        B := V[(CY * 16 + R) * 128 + CX];  { eight pixels of line R in this cell }
        while B <> 0 do
        begin
          Inc(N, B and 1);
          B := B shr 1;
        end;
      end;
      Line := Line + Ramp[1 + (N * 9) div 128];  { 0 to 128 lit pixels become one of ten characters }
    end;
    WriteLn(Line, '|');
  end;
end;

{ The size of a file on the host, in bytes. }
function HostSize(const Path: string): Int64;
var
  Fs: TFileStream;
begin
  Fs := TFileStream.Create(Path, fmOpenRead);
  try
    Result := Fs.Size;
  finally
    Fs.Free;
  end;
end;

{ Run one of the game's benchmarks and return how many steps it took, from
  the typing of the command to the closing message. The screen is cleared
  afterwards, so that the next call does not find this message again. }
function BenchSteps(S: TSession; const Cmd: string): Int64;
var
  M: Int64;
begin
  M := S.Cpu.StepCount;
  S.TypeLine(Cmd);
  WaitScreenBudget(S, 'firebreak bench done', Cmd, 2000000000);
  Result := S.Cpu.StepCount - M;
  S.WaitFor('# ', 'prompt after ' + Cmd, 200000000);
  S.TypeLine('clear');
  S.WaitFor('# ', 'clear', 200000000);
end;

{ Measure one operation of the game. Running it once and eleven times and
  taking the difference removes the cost of starting the program. }
procedure Prof(S: TSession; const F, What: string);
var
  A, B: Int64;
begin
  A := BenchSteps(S, 'firebreak -' + F + ' 1');
  B := BenchSteps(S, 'firebreak -' + F + ' 11');
  WriteLn('  PROFILE ', What, ': ', (B - A) div 10, ' steps each (startup ~',
    A - (B - A) div 10, ')');
end;

{ (Shared from the maze game's tools/mzrun.pas.)
  Approximate Z8001 cycle cost of the instruction at the pc, from the
  Z8000 CPU technical manual timing tables (segmented mode, no memory
  wait states). The emulator itself counts instructions, not cycles;
  this is an ESTIMATE for real-speed frame rates [TBD: no hardware
  measurement]. Mode bits 15-14 of the opcode: 10 register, 00
  indirect/immediate, 01 direct/indexed. }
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

{ Run the game's demonstration, in which it plays itself for a fixed number
  of frames, and find out where the time goes. The cost of every
  instruction is added to a counter for its address, which gives a table of
  the most expensive parts of the program. }
procedure ProfDemo(S: TSession);
var
  Hist: array[0..4095] of Int64;  { cycles per 16 bytes of user code }
  Hist2: array[0..255] of Int64;  { cycles per 256 bytes of user code }
  CycU, CycS, StU, StS, M, N, Best, C1: Int64;  { cycles and steps, in user and system mode }
  I, J, K: LongInt;
  Done: Boolean;
  SavePc: LongWord;
  Op1, Op2: Word;
begin
  { every step is charged its estimated real Z8001 cycles, so the report
    gives both the emulator's view (steps) and real-hardware time }
  FillChar(Hist, SizeOf(Hist), 0);
  FillChar(Hist2, SizeOf(Hist2), 0);
  CycU := 0; CycS := 0; StU := 0; StS := 0;
  M := S.Cpu.StepCount;
  S.TypeLine('firebreak -d ' + IntToStr(DEMO_FRAMES));
  N := 0;
  Done := False;
  while (not Done) and (N < 600000000) do
  begin
    for I := 1 to 1000000 do
    begin
      if not S.Cpu.Halt then
      begin
        { Read the next two words of the program without executing them,
          and put the program counter back. The reading fails when the
          memory management refuses it; then the instruction counts with
          the default cost. }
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
        end
        else
        begin
          Inc(CycU, C1); Inc(StU);
          Inc(Hist[(SavePc shr 4) and 4095], C1);
          Inc(Hist2[(SavePc shr 8) and 255], C1);
        end;
      end;
      S.TapStep;
    end;
    Inc(N, 1000000);
    { The demonstration prints this line when it has ended. }
    if Pos('firebreak demo frames=', THiResConsole(S.Board.Video).KernelText) > 0 then
      Done := True;
  end;
  if not Done then
  begin
    WriteLn('  demo did not report after ', N, ' steps; pc=',
      IntToHex(S.Cpu.Pc, 8), ' user steps=', StU, ' system steps=', StS);
    AsciiShot(S, 'demo-stuck');
    DumpScreen(S, 'demo-stuck');
    Die('the demo never reported');
  end;
  N := S.Cpu.StepCount - M;
  { The emulator runs at a certain number of steps per second on a given
    computer; 7 and 5.4 million are speeds that were measured on two of
    them. }
  WriteLn('  demo: ', DEMO_FRAMES, ' frames in ', N, ' steps = ',
    N div DEMO_FRAMES, ' steps/frame (', (7000000 * DEMO_FRAMES) div N,
    ' fps at 7M steps/s, ', (5400000 * DEMO_FRAMES) div N,
    ' fps at 5.4M steps/s)');
  if CycU + CycS > 0 then
    WriteLn('  real-hardware estimate: ', (CycU + CycS) div DEMO_FRAMES,
      ' Z8001 cycles/frame (user ', CycU div DEMO_FRAMES, ', system ',
      CycS div DEMO_FRAMES, ') = ',
      FormatFloat('0.0', 6000000.0 * DEMO_FRAMES / (CycU + CycS)),
      ' fps at 6 MHz, ',
      FormatFloat('0.0', 10000000.0 * DEMO_FRAMES / (CycU + CycS)),
      ' fps at 10 MHz (no wait states)');
  { The kernel's share, then the thirty most expensive places in the game. }
  WriteLn('  PROFILE user steps=', StU, ' system steps=', StS,
    ' system=', (StS * 100) div (StU + StS + 1), '%');
  for K := 1 to 30 do
  begin
    Best := 0;
    J := -1;
    for I := 0 to 4095 do
      if Hist[I] > Best then
      begin
        Best := Hist[I];
        J := I;
      end;
    if J < 0 then
      Break;
    WriteLn('  PROFILE user pc=', IntToHex(J * 16, 4), ' ',
      (Best * 1000) div (CycU + CycS), ' permille of cycles');
    Hist[J] := 0;
  end;
  { every 256-byte stretch of code with at least 0.5% of the cycles
    (the top-30 buckets above are already zeroed: add them back) }
  for I := 0 to 255 do
  begin
    Best := Hist2[I];
    if Best * 1000 >= 5 * (CycU + CycS) then
      WriteLn('  PROFILE code ', IntToHex(I * 256, 4), '-', IntToHex(I * 256 + 255, 4),
        ' ', (Best * 1000) div (CycU + CycS), ' permille of cycles');
  end;
end;

{ Press one key given by its scan code, for keys like Escape that have no
  character. }
procedure KeyCode(S: TSession; Code: Integer);
var
  N: LongInt;
begin
  S.Kbd.Press(Char(Code));
  N := 0;
  repeat
    S.TapStep;
    Inc(N);
  until (not S.Kbd.KeyPending) or (N >= CONSUME_STEPS);
  S.Run(SETTLE_STEPS);
end;

{ Press the key of one character, without Enter. }
procedure Key(S: TSession; Ch: Char);
begin
  KeyCode(S, ScanCode(Ch));
end;

var
  SrcPath, OutPath, RomLo, RomHi, Vol1, Vol2, Vol3: string;
  Mark, N: Int64;
  I: Integer;
  S: TSession;
  Blocks: LongInt;
  
begin
  { The files that every run needs: the two halves of the boot ROM, and the
    three Coherent floppies (Vol1 for the hi-res screen). }
  RomLo := 'assets/roms/EPROM_C_900_boot-L_V_1.0.bin';
  RomHi := 'assets/roms/EPROM_C_900_boot-H_V_1.0.bin';
  Vol1 := 'assets/Coherent.0.7.3.Vol1.Hi.Res.bin';
  Vol2 := 'assets/Coherent.0.7.3.Vol2.bin';
  Vol3 := 'assets/Coherent.0.7.3.Vol3.bin';
  Blocks := 41616; { ST225 geometry, as mksysdisk }
  if ParamCount < 2 then
  begin
    WriteLn('usage: mkfirebreak SRC_FLOPPY OUT_HD_IMAGE [--verbose]');
    Halt(2);
  end;
  SrcPath := ParamStr(1);
  OutPath := ParamStr(2);
  if FindCmdLineSwitch('verbose') then
    VerboseFlag := True;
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

  WriteLn('[3] compile firebreak.c with Coherent cc');
  SwapFloppy(S, SrcPath);
  S.TypeLine('/etc/mount /dev/fd1 /f0');
  S.WaitFor('# ', 'the mount of the sources floppy', 100000000);
  S.TypeLine('cd /f0');
  S.WaitFor('# ', 'cd /f0', 200000000);
  S.TypeLine('ls -l');
  S.WaitFor('# ', 'ls -l', 200000000);
  DumpScreen(S, 'C-ls');
  S.TypeLine('wc art.h firebreak.c fbasm.s');
  S.WaitFor('# ', 'wc', 200000000);
  DumpScreen(S, 'C-wc');
  { gate: Coherent must read back every injected byte (blocks past
    the floppy driver's limit read as EOF - pinned in this campaign) }
  if Pos(' ' + IntToStr(HostSize('sw/own/firebreak/art.h')) + ' ',
    THiResConsole(S.Board.Video).KernelText) = 0 then
    Die('Coherent does not read back the whole art.h (see wc above)');
  if Pos(' ' + IntToStr(HostSize('sw/own/firebreak/fbasm.s')) + ' ',
    THiResConsole(S.Board.Video).KernelText) = 0 then
    Die('Coherent does not read back the whole fbasm.s (see wc above)');
  if Pos(' ' + IntToStr(HostSize('sw/own/firebreak/firebreak.c')) + ' ',
    THiResConsole(S.Board.Video).KernelText) = 0 then
    Die('Coherent does not read back the whole firebreak.c (see wc above)');
  Mark := S.Cpu.StepCount;
  S.TypeLine('cc -i -O firebreak.c fbasm.s');
  S.WaitFor('# ', 'the Coherent cc compile of firebreak.c', CC_TIMEOUT);
  WriteLn('  cc took ', S.Cpu.StepCount - Mark, ' steps');
  DumpScreen(S, 'C-cc');
  S.TypeLine('mv l.out /bin/firebreak');
  S.WaitFor('# ', 'mv l.out', 200000000);
  { Coherent's cc writes l.out only when the compilation succeeded. When mv
    cannot find the file, stop here, with the messages of cc still on the
    screen. }
  if Pos('mv: l.out', THiResConsole(S.Board.Video).KernelText) > 0 then
  begin
    DumpScreen(S, 'FAIL-cc');
    Die('cc firebreak.c produced no l.out (see the cc output above)');
  end;
  S.TypeLine('size /bin/firebreak');
  S.WaitFor('# ', 'size', 200000000);
  DumpScreen(S, 'C-size');
  S.TypeLine('cd /');
  S.WaitFor('# ', 'cd /', 200000000);
  S.TypeLine('/etc/umount /dev/fd1');
  S.WaitFor('# ', 'umount', 200000000);

  WriteLn('[4] benchmark + PC-sampling profile: firebreak -d ', DEMO_FRAMES);
  ProfDemo(S);
  DumpScreen(S, 'D-demo');
  { function addresses, a page at a time, to read the profile by name }
  for I := 0 to 2 do
  begin
    S.TypeLine('firebreak -a ' + IntToStr(I));
    S.WaitFor('# ', 'firebreak -a', 200000000);
    WriteLn('  [addresses page ', I, ']');
    WriteLn(THiResConsole(S.Board.Video).KernelText);
  end;

  { A short game with real key presses: start, turn the hose, spray, walk,
    pause, and leave with Escape. Pictures are saved at each stage for a
    person to look at. }
  WriteLn('[5] play from the shell with keys');
  S.TypeLine('firebreak');
  S.Run(40000000);
  DumpPbm(S, 'firebreak-1-title.pbm');
  AsciiShot(S, 'title');
  Key(S, ' ');
  S.Run(30000000);
  DumpPbm(S, 'firebreak-2-start.pbm');
  AsciiShot(S, 'stage start');
  Key(S, 'w');
  for I := 1 to 12 do
  begin
    Key(S, ' ');
    S.Run(4000000);
  end;
  Key(S, 'e');
  S.Run(8000000);
  Key(S, 'f');
  S.Run(8000000);
  Key(S, 'q');
  for I := 1 to 12 do
  begin
    Key(S, ' ');
    S.Run(4000000);
  end;
  DumpPbm(S, 'firebreak-3-play.pbm');
  AsciiShot(S, 'play');
  Key(S, 'p');
  S.Run(4000000);
  DumpPbm(S, 'firebreak-4-pause.pbm');
  Key(S, ' ');
  S.Run(2000000);
  KeyCode(S, $01);   { Esc: back to the title }
  S.Run(30000000);
  AsciiShot(S, 'after esc');
  KeyCode(S, $01);   { Esc on the title: quit to the shell }
  WaitScreenBudget(S, 'Thanks for fighting the fire', 'the quit message',
    200000000);
  DumpScreen(S, 'E-quit');
  S.TypeLine('ls /tmp');
  S.WaitFor('# ', 'ls /tmp', 200000000);
  DumpScreen(S, 'E-tmp');

  WriteLn('[6] sync and flush the finished system');
  S.TypeLine('sync');
  S.WaitFor('# ', 'sync', 200000000);
  S.Run(20000000);
  FlushHd(S, OutPath);

  { The last proof is the way a player will use the disk: a new machine,
    only this hard disk, and the game must start. }
  WriteLn('[7] SESSION C - boot the shipped disk alone and run the game');
  S.Free;
  S := TSession.Create(RomLo, RomHi, OutPath, '', VerboseFlag);
  S.Run(20000000);
  if THiResConsole(S.Board.Video).LoadKernelFont(S.Cpu.Mem, $A3AE6) =
    $FFFFFFFF then
    Die('kernel font table not found in RAM (shipped-disk boot)');
  N := 0;
  while (N < 400000000) and
    (Pos('# ', THiResConsole(S.Board.Video).KernelText) = 0) and
    (Pos('login:', THiResConsole(S.Board.Video).KernelText) = 0) do
  begin
    S.Run(1000000);
    Inc(N, 1000000);
  end;
  DumpScreen(S, 'F-boot');
  if Pos('login:', THiResConsole(S.Board.Video).KernelText) > 0 then
  begin
    S.TypeLine('root');
    S.WaitFor('# ', 'root shell on the shipped disk', 200000000);
  end;
  S.TypeLine('firebreak -d 30');  { a short demonstration is enough here }
  WaitScreenBudget(S, 'firebreak demo frames=', 'the demo on the shipped disk',
    1000000000);
  DumpScreen(S, 'F-demo');
  WriteLn('PASS: firebreak compiled, benchmarked, played, quit, and runs ',
    'from the shipped disk');
end.

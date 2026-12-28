{$mode objfpc}{$H+}{$B+}
program mkgemaes;

{ First run of the GEM AES on the C900 (gem900 port). Derived from
  tools/mkgemmouse.pas (same session/typing machinery, the same real
  Coherent `build` of a hi-res dev system, and the scripted serial
  mouse). After the build it mounts a floppy carrying the AES and
  Desktop sources (Commodore_900_software ports/gem900, packed as shell
  archives), the segld loader and the big-endian resources, and runs
  gemaes.sh there: it compiles every module with Coherent's own cc and
  links segld.
  Then it starts GEM through segld (run.sh): the AES runs the FreeGEM
  Desktop, linked in with it. It dumps the screen as PBM at intervals,
  opens the File menu with the serial mouse, then clicks on the empty
  desktop. The hard disk is flushed to gemaes-hd.img at the end so the build and run logs
  (/aes/build.log, /aes/run.log) can be read off-line.

  usage: mkgemaes SRC_FLOPPY [--verbose] }
{ House conventions: [C]/[S]/[TBD] evidence marks; the typing
  protocol and the live space scan-code check below come from the
  proven 5c login suite in this repo (kept verbatim from
  mkcoherent.pas). }



uses
  SysUtils, Classes, C900P.Cpu.K, C900P.Cpu, C900P.Board, C900P.Machine,
  C900P.Cio, C900P.Scc, C900P.Hdc, C900P.Video.Hires, C900P.Mouse;

const
  WUMP_HOST_SRC = 'sw/ports/gem900/coherent/gemmouse.c'; { Commodore_900_software checkout }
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
end;

{ compare the live bitmap with a host-rendered reference PBM (P4,
  1 = black; the C900 stores black as 0 bits). Rows from FromRow down
  are the console's last text lines, where the shell prompt lands. }
procedure CompareWithReference(S: TSession; const Path: string;
  Rows: LongInt);
var
  Ref: TByteArr;
  P: PByteArray;
  Off, I, Diff, FirstRow: LongInt;
begin
  Ref := LoadFileBytes(Path);
  { The picture is the end of the file, so whatever stands before it is the
    header. }
  Off := Length(Ref) - 1024 * 800 div 8;
  if Off < 0 then
    Die('reference PBM too short: ' + Path);
  P := PByteArray(THiResConsole(S.Board.Video).Vram);
  Diff := 0;
  FirstRow := -1;
  for I := 0 to Rows * 128 - 1 do
    if P^[I] <> ((not Ref[Off + I]) and $FF) then
    begin
      Inc(Diff);
      if FirstRow < 0 then
        FirstRow := I div 128;
    end;
  WriteLn('  bitmap vs host reference, rows 0..', Rows - 1, ': ', Diff,
    ' differing bytes (first at row ', FirstRow, ')');
  if Diff <> 0 then
    Die('the C900 screen does not match the host rendering of the VDI demo');
end;

const
  { The mouse pointer of the VDI server, 16 rows of 16 pixels. The highest
    bit is the leftmost pixel. }
  ARROW: array[0..15] of LongWord = ($8000, $C000, $E000, $F000, $F800,
    $FC00, $FE00, $FF00, $FF80, $FC00, $EC00, $C600, $8600, $0300, $0300,
    $0000);

{ the reference bitmap as the C900 stores it (black = 0 bits) }
function RefRaw(const Path: string): TByteArr;
var
  Ref: TByteArr;
  Off, I: LongInt;
begin
  Ref := LoadFileBytes(Path);
  Off := Length(Ref) - 1024 * 800 div 8;
  SetLength(Result, 1024 * 800 div 8);
  for I := 0 to High(Result) do
    Result[I] := (not Ref[Off + I]) and $FF;
end;

{ XOR the vdisrv arrow at (X,Y) into a raw bitmap copy }
procedure XorArrow(var B: TByteArr; X, Y: LongInt);
var
  R, Col, Sh: LongInt;
  Bits: LongWord;
begin
  { The pointer may start in the middle of a byte. Shift each row to its
    place; it then touches up to three bytes. }
  Col := X shr 3;
  Sh := X and 7;
  for R := 0 to 15 do
  begin
    if Y + R >= 800 then
      Break;
    Bits := ARROW[R] shl (8 - Sh);
    B[(Y + R) * 128 + Col] := B[(Y + R) * 128 + Col] xor ((Bits shr 16) and $FF);
    if Col + 1 < 128 then
      B[(Y + R) * 128 + Col + 1] := B[(Y + R) * 128 + Col + 1] xor ((Bits shr 8) and $FF);
    if Col + 2 < 128 then
      B[(Y + R) * 128 + Col + 2] := B[(Y + R) * 128 + Col + 2] xor (Bits and $FF);
  end;
end;

{ Count the bytes in the first Rows lines of the screen that differ from
  the bitmap Want. }
function DiffRows(S: TSession; const Want: TByteArr; Rows: LongInt): LongInt;
var
  P: PByteArray;
  I: LongInt;
begin
  P := PByteArray(THiResConsole(S.Board.Video).Vram);
  Result := 0;
  for I := 0 to Rows * 128 - 1 do
    if P^[I] <> Want[I] then
      Inc(Result);
end;

{ Run N steps with the mouse connected. Pump counts the time that a byte
  takes on the serial line and hands the next one to the chip. }
procedure RunWithMouse(S: TSession; M: TSerialMouse; N: Int64);
var
  I: Int64;
begin
  I := 0;
  while I < N do
  begin
    S.TapStep;
    M.Pump(1);
    Inc(I);
  end;
end;

{ deliver everything queued, then settle }
var
  MouseDead: Boolean = False;	{ GEM has gone: skip the rest, still flush }

procedure Drain(S: TSession; M: TSerialMouse; const What: string);
var
  N: Int64;
begin
  if MouseDead then
    Exit;
  N := 0;
  { Pending is the number of bytes that the mouse still has to send. }
  while (M.Pending > 0) and (N < 50000000) do
  begin
    S.TapStep;
    M.Pump(1);
    Inc(N);
  end;
  if M.Pending > 0 then
  begin
    { GEM is not reading the mouse any more (it exited or crashed):
      say so, stop clicking, and go on to flush the disk for the logs }
    WriteLn('mkgemaes: the mouse port never took ' + What + ' (' +
      IntToStr(M.Pending) + ' bytes still queued); skipping the rest');
    MouseDead := True;
    Exit;
  end;
  RunWithMouse(S, M, 2000000);
  WriteLn('  mouse: ', What, ' delivered in ', N, ' steps');
end;

var
  SrcPath, RomLo, RomHi, Vol1, Vol2, Vol3: string;
  S: TSession;
  Blocks: LongInt;
  Mouse: TSerialMouse;

{ Run Steps steps, then save the screen as a picture and print its text. }
procedure Shot(const Name: string; Steps: Int64);
begin
  RunWithMouse(S, Mouse, Steps);
  DumpPbm(S, Name);
  WriteLn('  screen: ', Name);
  WriteLn(THiResConsole(S.Board.Video).KernelText);
end;

{ deliver what is queued, then settle Settle steps (Drain settles 2M,
  too long for the two clicks of a double click) }
procedure QuickDrain(Settle: Int64);
var
  N: Int64;
begin
  if MouseDead then
    Exit;
  N := 0;
  while (Mouse.Pending > 0) and (N < 50000000) do
  begin
    S.TapStep;
    Mouse.Pump(1);
    Inc(N);
  end;
  if Mouse.Pending > 0 then
  begin
    WriteLn('mkgemaes: the mouse port stopped taking bytes');
    MouseDead := True;
    Exit;
  end;
  RunWithMouse(S, Mouse, Settle);
end;

{ Move the mouse by DX, DY pixels. What names the place for the log. A
  mouse only knows distances, so the comments in the script below keep
  track of where the pointer is. }
procedure MoveTo(DX, DY: LongInt; const What: string);
begin
  Mouse.Move(DX, DY);
  Drain(S, Mouse, 'move to ' + What);
end;

{ Press and release the left button. }
procedure Click(const What: string);
begin
  Mouse.SetButtons(MOUSE_BTN_LEFT);
  Drain(S, Mouse, 'button down on ' + What);
  Mouse.SetButtons(0);
  Drain(S, Mouse, 'button up on ' + What);
end;

{ Click twice, fast enough for GEM to take it as a double click. }
procedure DoubleClick(const What: string);
begin
  Mouse.SetButtons(MOUSE_BTN_LEFT);
  QuickDrain(60000);
  Mouse.SetButtons(0);
  QuickDrain(60000);
  Mouse.SetButtons(MOUSE_BTN_LEFT);
  QuickDrain(60000);
  Mouse.SetButtons(0);
  Drain(S, Mouse, 'double click on ' + What);
end;

{ type keys into GEM without the closing Enter (TypeLine adds one) }
procedure TypeKeys(const T: string);
var
  I, Code, N: LongInt;
begin
  for I := 1 to Length(T) do
  begin
    Code := ScanCode(T[I]);
    if Code < 0 then
      Die('cannot type character ' + IntToStr(Ord(T[I])));
    S.Kbd.Press(Char(Code));
    N := 0;
    repeat
      S.TapStep;
      Inc(N);
    until (not S.Kbd.KeyPending) or (N >= CONSUME_STEPS);
    RunWithMouse(S, Mouse, SETTLE_STEPS);
  end;
end;

{ press, move with the button held, release: a Desktop drag }
{ GEM takes the press where the pointer is when it gets round to the
  button event, so the press settles well before the pointer moves
  (run 49181691269: a 200000-step settle pressed at the midpoint) }
procedure Drag(DX, DY: LongInt; const What: string);
var
  I: LongInt;
begin
  Mouse.SetButtons(MOUSE_BTN_LEFT);
  QuickDrain(4000000);
  { Move in four steps, so that GEM sees the pointer pass. The differences
    of the rounded quarters add up to exactly DX and DY. }
  for I := 1 to 4 do
  begin
    Mouse.Move(DX * I div 4 - DX * (I - 1) div 4,
      DY * I div 4 - DY * (I - 1) div 4);
    QuickDrain(400000);
  end;
  Drain(S, Mouse, 'drag ' + What);
  Mouse.SetButtons(0);
  Drain(S, Mouse, 'drop ' + What);
end;

begin
  { The files that every run needs: the two halves of the boot ROM, and the
    three Coherent floppies (Vol1 for the hi-res screen). }
  RomLo := 'assets/roms/EPROM_C_900_boot-L_V_1.0.bin';
  RomHi := 'assets/roms/EPROM_C_900_boot-H_V_1.0.bin';
  Vol1 := 'assets/Coherent.0.7.3.Vol1.Hi.Res.bin';
  Vol2 := 'assets/Coherent.0.7.3.Vol2.bin';
  Vol3 := 'assets/Coherent.0.7.3.Vol3.bin';
  Blocks := 41616;
  if ParamCount < 1 then
  begin
    WriteLn('usage: mkgemaes SRC_FLOPPY [--verbose]');
    Halt(2);
  end;
  SrcPath := ParamStr(1);
  if FindCmdLineSwitch('verbose') then
    VerboseFlag := True;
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

  WriteLn('[3] compile the AES and link segld with Coherent cc');
  SwapFloppy(S, SrcPath);
  S.TypeLine('/etc/mount /dev/fd1 /f0');
  S.WaitFor('# ', 'the mount of the sources floppy', 100000000);
  S.TypeLine('sh /f0/gemaes.sh');  { compiles and links everything }
  S.WaitFor('# ', 'the AES build script', 30000000000);
  DumpScreen(S, 'gemaes-built');
  S.TypeLine('sync');
  S.WaitFor('# ', 'sync', 200000000);
  FlushHd(S, 'gemaes-built.img');

  { Connect the mouse to the first additional serial chip, which is
    /dev/tty52, and start GEM. }
  WriteLn('[4] run the AES through segld');
  Mouse := TSerialMouse.Create(TSccConsole(S.Board.AuxSccs[0]));
  S.TypeLine('sh /f0/run.sh');
  Shot('gemaes-1.pbm', 300000000);
  Shot('gemaes-2.pbm', 700000000);
  Shot('gemaes-3.pbm', 1000000000);

  WriteLn('[5] the File menu with the serial mouse');
  { the cursor starts at the centre (512,400). GEM/3 moves the Desk title
    to the right end of the bar (it shows the program's name), so File
    is the first title, x 16..63 (run 48969661993); the bar is y 0..18 }
  Mouse.Move(-472, -392);
  Drain(S, Mouse, 'move to the File title');
  Shot('gemaes-5-file.pbm', 300000000);

  WriteLn('[6] away from the menu, and a click on the empty desktop');
  Mouse.Move(400, 500);
  Drain(S, Mouse, 'move to the desktop');
  Mouse.SetButtons(MOUSE_BTN_LEFT);
  Drain(S, Mouse, 'left button down');
  Mouse.SetButtons(0);
  Drain(S, Mouse, 'left button up');
  Shot('gemaes-6-desk.pbm', 300000000);

  WriteLn('[7] select the C: drive, then File, Open');
  { the mouse is at (440,508); the C: icon is at x 944..976, y 30..46
    (run 48980656272) }
  Mouse.Move(520, -468);
  Drain(S, Mouse, 'move to the C: icon');
  Mouse.SetButtons(MOUSE_BTN_LEFT);
  Drain(S, Mouse, 'left button down on C:');
  Mouse.SetButtons(0);
  Drain(S, Mouse, 'left button up');
  Shot('gemaes-7-csel.pbm', 200000000);
  { File is at x 16..63 of the bar, Open the first item, y about 26 }
  Mouse.Move(-920, -32);
  Drain(S, Mouse, 'move to the File title');
  Shot('gemaes-7b-file.pbm', 200000000);
  Mouse.Move(0, 18);
  Drain(S, Mouse, 'move to Open');
  Mouse.SetButtons(MOUSE_BTN_LEFT);
  Drain(S, Mouse, 'left button down on Open');
  Mouse.SetButtons(0);
  Drain(S, Mouse, 'left button up');
  Shot('gemaes-8-window.pbm', 1000000000);

  WriteLn('[9] browse: into GEMAPPS, back out, scroll, D:, then Quit');
  { the mouse is on Open, about (40,26); the window is x 16..543,
    y 320..447, its first icon GEMAPPS at about (64,378) }
  MoveTo(24, 352, 'the GEMAPPS folder');
  DoubleClick('GEMAPPS');
  Shot('gemaes-9-folder.pbm', 600000000);
  { the close box at (25,328) goes back up to C:\ }
  MoveTo(-39, -50, 'the close box');
  Click('the close box');
  Shot('gemaes-10-back.pbm', 600000000);
  { the right scroll arrow at (517,437), twice, then back with the
    left arrow at (25,437) }
  MoveTo(492, 109, 'the right scroll arrow');
  Click('the right arrow');
  Click('the right arrow again');
  Shot('gemaes-11-scroll.pbm', 400000000);
  MoveTo(-492, 0, 'the left scroll arrow');
  Click('the left arrow');
  Click('the left arrow again');
  { D: is at about (958,90) }
  MoveTo(933, -347, 'the D: icon');
  DoubleClick('D:');
  Shot('gemaes-12-d.pbm', 1000000000);

  WriteLn('[10] Info/Rename on D:, the free space');
  { select D: (still under the mouse), then File at (40,8) and
    Info/Rename, the third item, at about (40,58) }
  Click('the D: icon');
  MoveTo(-918, -82, 'the File title');
  MoveTo(0, 50, 'Info/Rename');
  Click('Info/Rename');
  Shot('gemaes-13-info.pbm', 800000000);
  S.TypeLine('');
  RunWithMouse(S, Mouse, 300000000);

  WriteLn('[11] Info on DEMO.APP, then run it and come back');
  { top the C: window by its info line at (300,340): a click in a
    window that is not on top only tops it }
  MoveTo(260, 282, 'the C: window info line');
  Click('the C: window');
  { DEMO.APP at about (272,378): select it, File, Info/Rename }
  MoveTo(-28, 38, 'DEMO.APP');
  Click('DEMO.APP');
  MoveTo(-232, -370, 'the File title');
  MoveTo(0, 50, 'Info/Rename');
  Click('Info/Rename');
  Shot('gemaes-14-finfo.pbm', 800000000);
  S.TypeLine('');
  RunWithMouse(S, Mouse, 300000000);
  MoveTo(232, 320, 'DEMO.APP');
  DoubleClick('DEMO.APP');
  Shot('gemaes-15-demo.pbm', 1500000000);
  S.TypeLine('');
  Shot('gemaes-15b-demo.pbm', 300000000);
  { the demo's File at (40,8), Quit at (40,26) }
  MoveTo(-232, -370, 'the demo File title');
  MoveTo(0, 18, 'the demo Quit');
  Click('the demo Quit');
  Shot('gemaes-16-back.pbm', 1500000000);

  WriteLn('[12] New Folder, copy a file to D:, delete it');
  { File at (40,8), New Folder... the fifth item at about (40,90);
    the name is typed into the dialog and Enter makes the folder }
  MoveTo(0, -18, 'the File title');
  MoveTo(0, 82, 'New Folder');
  Click('New Folder');
  Shot('gemaes-17-newfolder.pbm', 800000000);
  TypeKeys('work');
  Shot('gemaes-17b-typed.pbm', 200000000);
  S.TypeLine('');
  Shot('gemaes-18-folder.pbm', 800000000);
  { WORK now sorts second, so DEMO.APP is the fourth icon, at about
    (376,378): drag it into the D: window at (300,180) }
  MoveTo(336, 288, 'DEMO.APP');
  Drag(-76, -198, 'DEMO.APP to the D: window');
  Shot('gemaes-19-copy.pbm', 800000000);
  S.TypeLine('');
  Shot('gemaes-20-copied.pbm', 1500000000);
  { top C: by its info line (300,347), then drag WORK (168,378) onto
    the wastebasket's label at about (840,475): its picture is mostly
    see-through, and a drop there falls on the bare desktop }
  MoveTo(0, 167, 'the C: info line');
  Click('the C: window');
  MoveTo(-132, 31, 'the WORK folder');
  Drag(672, 97, 'WORK to the wastebasket');
  Shot('gemaes-21-delete.pbm', 800000000);
  { the delete dialog's default is Cancel: click its OK at (575,264) }
  MoveTo(-265, -211, 'the delete OK button');
  Click('OK');
  Shot('gemaes-22-deleted.pbm', 1500000000);

  WriteLn('[13] the Options menu');
  { Options at (100,8); then close it with a click on the bare
    desktop at (700,600) }
  MoveTo(-475, -256, 'the Options title');
  Shot('gemaes-22b-options.pbm', 300000000);
  MoveTo(600, 592, 'the bare desktop');
  Click('the bare desktop');

  WriteLn('[14] File, Quit');
  { File at (40,8), Quit the last item at about (40,186) }
  MoveTo(-660, -592, 'the File title');
  MoveTo(0, 178, 'Quit');
  Click('Quit');
  Shot('gemaes-23-quit.pbm', 600000000);

  { GEM has ended. Look at the files it left, and save the disk with the
    logs. }
  S.Run(200000000);
  S.TypeLine('ls -l /gem /');
  Shot('gemaes-24-ls.pbm', 300000000);
  S.TypeLine('sync');
  S.Run(200000000);
  FlushHd(S, 'gemaes-hd.img');
  WriteLn('done: gemaes-hd.img (logs in /aes)');
end.

{$mode objfpc}{$H+}{$B+}
{ fbprobe answers a question about the running kernel by experiment. It
  boots Coherent, saves the screen, runs one shell command (--cmd), and
  reports how many bytes of the screen memory changed. The default command
  writes to /dev/mem at the address of the screen and so shows that a
  program can draw on it.

  With "--inject N TEXT" it also sends text into serial channel N and shows
  whether the kernel reads it. That is how the port of the serial mouse was
  found.

  usage: fbprobe [--cmd LINE] [--inject N TEXT] [--boot IMAGE]

  The comment below belongs to mkcoherent.pas, from which this program was
  made. }
program fbprobe;

{ Headless Coherent filesystem-image factory - Pascal port of the Python
  oracle repo's tools/mkcoherent.py (recipe: C900 Release Notes
  section 4). Boots the real Coherent 0.7.3 with the boot EPROMs,
  logs in as root over the emulated console, swaps the PDMAC hard-disk
  medium for a blank one mid-session, builds a filesystem with
  Coherent's own /etc/mkfs (/dev/hd0, 2300 blocks, mount at /f0),
  copies a seed file on, unmounts, syncs, and finally FLUSHES the
  in-memory medium back to the image file - the save path the PDMAC
  never had (its writes lived only in RAM).

  usage: mkcoherent OUT [--blocks N] [--src FILE] [--verify]
                     [--verbose] [--rom-lo PATH] [--rom-hi PATH]
                     [--boot PATH]

  House conventions: empirically pinned constants carry [C] tags and
  point at their evidence; the typing protocol and park constants
  come from the proven 5c login suite in this repo (tests/
  test_login_shell.pas). The SPACE scan code (0x39) is live-pinned
  [C: Python-oracle run 2026-12-08 + V3 CI run 48085719983 - typing
  'ls /etc' after the root login lists the directory, space intact
  (the typed-line echo itself decodes with a spurious gap)]; every
  run still live-verifies it via the ls /etc screen listing. }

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
    constructor Create(const ARomLo, ARomHi, ABoot: string;
      AVerbose: Boolean);
    procedure TapStep;  { one step, listening to the shell's output }
    procedure Run(N: LongWord);  { N steps }
    procedure BootToShell;  { from power-on to the first '# ' prompt }
    procedure TypeLine(const S: string);  { type one line and press Enter }
    function WaitFor(const Needle, What: string): string;
    function WaitScreen(const Needle, What: string): string;
    function RamContains(const Sub: string): Boolean;  { is this text in memory? }
    function EchoSince(Mark: LongInt): string;  { console text from Mark on }
    function TailText(N: LongInt): string;  { the last N console characters }
    procedure InsertHardDisk(Blocks: LongInt);  { put in an empty hard disk }
    function CmdLogText(N: LongInt): string;  { the last N disk commands }
  end;

{ Print a message and stop with exit code 1. }
procedure Die(const Msg: string);
begin
  WriteLn('fbprobe: ', Msg);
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

constructor TSession.Create(const ARomLo, ARomHi, ABoot: string;
  AVerbose: Boolean);
begin
  inherited Create;
  Verbose := AVerbose;
  { hd AND floppy = Vol 1 image: rootdev doctrine (proven by the 5c
    login suite in this repo) }
  MakeMachine('hires', Cpu, Board, ABoot, ABoot, ARomLo, ARomHi, 1024);  { 1024 = KB of main memory }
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
function TSession.WaitFor(const Needle, What: string): string;
var
  Mark, LastLen, Len, N, L, I: LongInt;
  Ok: Boolean;
begin
  Mark := Length(Console);
  L := Length(Needle);
  LastLen := Mark;
  N := 0;
  Ok := False;
  while (N < PROMPT_TIMEOUT) and (not Ok) do
  begin
    TapStep;
    Inc(N);
    Len := Length(Console);
    if Len <> LastLen then
    begin
      LastLen := Len;
      if Len - Mark >= L then
      begin
        Ok := True;
        for I := 0 to L - 1 do
          if Console[Len - L + I] <> Ord(Needle[I + 1]) then
            Ok := False;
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

{ ---------------------------------------------------- fbprobe main }

{ Write the 1024x800 1bpp hi-res bitmap as a PBM (P4: 1 = black;
  the card's bit sense is copied as-is, MSB = leftmost pixel). }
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

{ Count the bytes of the screen memory that differ from the copy Before. }
function VramDiff(S: TSession; const Before: TByteArr): LongInt;
var
  I: LongInt;
  P: PByteArray;
begin
  Result := 0;
  P := PByteArray(THiResConsole(S.Board.Video).Vram);
  for I := 0 to (1024 * 800 div 8) - 1 do
    if P^[I] <> Before[I] then
      Inc(Result);
end;

{ Send Txt into channel B of a serial chip, byte by byte. Chip 0 is the one
  of the console, the others are the additional chips. After each byte,
  wait until the kernel has read it, or give up after two million steps.
  The log shows for each byte whether it was read. }
procedure Inject(S: TSession; Idx: Integer; const Txt: string);
var
  Scc: TSccConsole;
  K, N: LongInt;
begin
  if Idx = 0 then
    Scc := TSccConsole(S.Board.SccConsole)
  else
    Scc := TSccConsole(S.Board.AuxSccs[Idx - 1]);
  for K := 1 to Length(Txt) do
  begin
    Scc.SendB(Ord(Txt[K]));
    N := 0;
    repeat
      S.TapStep;
      Inc(N);
    until (not Scc.Ch[CH_B].RxAvail) or (N >= 2000000);
    WriteLn('  inject[', Idx, '] byte ', Ord(Txt[K]), ' consumed=',
      not Scc.Ch[CH_B].RxAvail, ' after ', N);
    S.Run(50000);
  end;
end;

var
  RomLo, RomHi, Boot, Cmd, A, InjTxt: string;
  I, InjIdx: LongInt;
  S: TSession;
  Snap: TByteArr;
  Scc0: TSccConsole;

begin
  { The files that every run needs: the two halves of the boot ROM, and the
    three Coherent floppies (Vol1 for the hi-res screen). }
  RomLo := 'assets/roms/EPROM_C_900_boot-L_V_1.0.bin';
  RomHi := 'assets/roms/EPROM_C_900_boot-H_V_1.0.bin';
  Boot := 'assets/Coherent.0.7.3.Vol1.Hi.Res.bin';
  Cmd := 'dd if=/bin/sh of=/dev/mem bs=512 seek=7936 count=40';
  InjIdx := -1;  { no injection unless asked for }
  InjTxt := '';
  I := 1;
  while I <= ParamCount do
  begin
    A := ParamStr(I);
    if A = '--cmd' then
    begin
      Inc(I);
      Cmd := ParamStr(I);
    end
    else if A = '--inject' then
    begin
      Inc(I);
      InjIdx := StrToInt(ParamStr(I));
      Inc(I);
      InjTxt := ParamStr(I) + #10;  { with a line feed at the end }
    end
    else if A = '--boot' then
    begin
      Inc(I);
      Boot := ParamStr(I);
    end;
    Inc(I);
  end;
  S := TSession.Create(RomLo, RomHi, Boot, True);
  S.BootToShell;
  DumpPbm(S, 'fb-before.pbm');
  SetLength(Snap, 1024 * 800 div 8);  { the screen before the command }
  Move(THiResConsole(S.Board.Video).Vram^, Snap[0], Length(Snap));
  S.TypeLine(Cmd);
  S.Run(3000000);
  if InjIdx >= 0 then
  begin
    Inject(S, InjIdx, InjTxt);
    S.Run(3000000);
    if InjIdx = 0 then
      Scc0 := TSccConsole(S.Board.SccConsole)
    else
      Scc0 := TSccConsole(S.Board.AuxSccs[InjIdx - 1]);
    { A kernel that has the port open as a terminal sends back what it
      reads. Print what the chip sent. }
    Write('  tx echo: ');
    for I := 0 to High(Scc0.Output) do
      Write(IntToHex(Scc0.Output[I], 2), ' ');
    WriteLn;
  end
  else
    S.Run(17000000);
  WriteLn('vram bytes changed: ', VramDiff(S, Snap));
  WriteLn('screen text:');
  WriteLn(THiResConsole(S.Board.Video).KernelText);
  DumpPbm(S, 'fb-after.pbm');
end.

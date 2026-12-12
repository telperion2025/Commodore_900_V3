{$mode objfpc}{$H+}{$B+}
program mzrun;

{ Maze raycaster benchmark gate. Copied from tools/mkgemmouse.pas
  (gem/serial-mouse branch); the comment below is that file's.

  Serial-mouse gate for the GEM port (step 1 of the input layer).
  Derived from tools/mksysdisk.pas (same session/typing machinery and
  the same real Coherent `build` of a hi-res dev system). After the
  build it mounts the sources floppy, compiles gemmouse.c with
  Coherent's OWN cc, runs it against /dev/tty52 (aux SCC 0, channel B
  - pinned by tools/fbprobe.pas: bytes injected there are consumed and
  echoed by the kernel tty driver), and plays a scripted Genius-style
  Mouse Systems mouse (src/C900P.Mouse.pas) into that port. Gate: the
  program reports the expected final position and buttons, and the
  hi-res bitmap is dumped as PBM with the XOR arrow drawn by the
  program through /dev/mem.

  usage: mkgemmouse SRC_FLOPPY [--verbose] }

{ House conventions: [C]/[S]/[TBD] evidence marks; the typing
  protocol and the live space scan-code check below come from the
  proven 5c login suite in this repo (kept verbatim from
  mkcoherent.pas). }



uses
  SysUtils, Classes, C900P.Cpu.K, C900P.Cpu, C900P.Board, C900P.Machine,
  C900P.Cio, C900P.Scc, C900P.Hdc, C900P.Video.Hires;

const
  WUMP_HOST_SRC = 'tools/maze-src/game.c';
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
    TotalSteps: Int64;  { every TapStep since the session began }
    EnterStep: Int64;   { TotalSteps when the last Enter was consumed }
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
  Inc(TotalSteps);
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
    EnterStep := TotalSteps;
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

{ Approximate Z8001 cycle cost of the instruction at the pc, from the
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


var
  S: TSession;
  F: TextFile;
  G: File;
  L, Cmd, Arg, RomLo, RomHi: string;
  P: Integer;
  T: Int64;
  Hist: array of Integer;
  Hits: TStringList;
  CycU, CycS, StU, StS: Int64;
  SysDetail: Boolean = False;
  SavePc: LongWord;
  Op1, Op2: Word;
  C1: LongInt;
  K: string;
  Idx: Integer;
  Budget: Int64;
  KeyGap: LongInt = 200000;
begin
  if ParamCount < 3 then
  begin
    WriteLn('usage: mzrun HD_IMG FLOPPY_IMG SCRIPT [--verbose]');
    Halt(2);
  end;
  RomLo := 'assets/roms/EPROM_C_900_boot-L_V_1.0.bin';
  RomHi := 'assets/roms/EPROM_C_900_boot-H_V_1.0.bin';
  VerboseFlag := FindCmdLineSwitch('verbose');
  { FLOPPY_IMG 'x' = no floppy at power-on (boot from the hd); any
    other path is in the drive at power-on (a boot floppy) }
  if ParamStr(2) = 'x' then
    S := TSession.Create(RomLo, RomHi, ParamStr(1), '', VerboseFlag)
  else
    S := TSession.Create(RomLo, RomHi, ParamStr(1), ParamStr(2), VerboseFlag);
  AssignFile(F, ParamStr(3));
  Reset(F);
  while not Eof(F) do
  begin
    ReadLn(F, L);
    if (L = '') or (L[1] = '#') then
      Continue;
    P := Pos(' ', L);
    if P = 0 then
    begin
      Cmd := L;
      Arg := '';
    end
    else
    begin
      Cmd := Copy(L, 1, P - 1);
      Arg := Copy(L, P + 1, Length(L));
    end;
    if Cmd = 'run' then
      S.Run(StrToInt(Arg))
    else if Cmd = 'font' then
    begin
      if THiResConsole(S.Board.Video).LoadKernelFont(S.Cpu.Mem, $A3AE6) =
        $FFFFFFFF then
        WriteLn('font not found');
    end
    else if Cmd = 'pc' then
    begin
      Write('PC=', IntToHex(S.Cpu.Pc, 8), ' FCW=', IntToHex(S.Cpu.Fcw, 4), ' R:');
      for Idx := 0 to 15 do Write(' ', IntToHex(S.Cpu.Regs[Idx], 4));
      WriteLn;
    end
    else if Cmd = 'ring' then
    begin
      { single-step until the pc leaves the game (segment < 3) after
        having been in it; print the last 64 pcs }
      SetLength(Hist, 64);
      C1 := 0; Idx := 0; T := 0;
      while T < StrToInt64(Arg) do
      begin
        S.Run(1); Inc(T);
        Hist[Idx and 63] := S.Cpu.Pc; Inc(Idx);
        if (S.Cpu.Pc shr 16) >= 3 then C1 := 1
        else if C1 = 1 then Break;
      end;
      WriteLn('ring after ', T, ' steps');
      for P := Idx - 64 to Idx - 1 do
        if P >= 0 then Write(IntToHex(Hist[P and 63], 6), ' ');
      WriteLn;
    end
    else if Cmd = 'dlog' then
      WriteLn(StringReplace(S.CmdLogText(StrToInt(Arg)), ' | ', LineEnding, [rfReplaceAll]))
    else if Cmd = 'memdump' then
    begin
      AssignFile(G, Arg);
      Rewrite(G, 1);
      BlockWrite(G, S.Cpu.Mem^[0], $100000);
      CloseFile(G);
    end
    else if Cmd = 'untilseg' then
    begin
      T := 0;
      while ((S.Cpu.Pc shr 16) <> LongWord(StrToInt(Arg))) and (T < 100000000) do
      begin
        S.Run(1); Inc(T);
      end;
      WriteLn('untilseg after ', T, ' steps, PC=', IntToHex(S.Cpu.Pc, 8));
    end
    else if Cmd = 'peek' then
    begin
      C1 := StrToInt(Arg);
      Write(IntToHex(C1, 6), ':');
      for Idx := 0 to 31 do Write(' ', IntToHex(S.Cpu.Mem^[C1 + Idx], 2));
      WriteLn;
    end
    else if Cmd = 'floppy' then
      SwapFloppy(S, Arg)
    else if Cmd = 'keys' then
    begin
      { press each character with no Enter, letting the program run
        a while after each one; '~' means space }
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
    end
    else if Cmd = 'gap' then
      KeyGap := StrToInt(Arg)
    else if Cmd = 'type' then
      S.TypeLine(Arg)
    else if Cmd = 'wait' then
      S.WaitFor(Arg, Arg, 3000000000)
    else if Cmd = 'waitscreen' then
      WaitScreenBudget(S, Arg, Arg, 400000000)
    else if Cmd = 'screen' then
      WriteLn(THiResConsole(S.Board.Video).KernelText)
    else if Cmd = 'pbm' then
      DumpPbm(S, Arg)
    else if Cmd = 'prof' then
    begin
      { sample the pc every 50 steps while the command runs }
      P := Pos(' ', Arg);
      Budget := StrToInt64(Copy(Arg, 1, P - 1));
      S.TypeLine(Copy(Arg, P + 1, Length(Arg)));
      SetLength(Hist, 0);
      Hits := TStringList.Create;
      Hits.Sorted := True;
      Hits.Duplicates := dupIgnore;
      T := 0;
      while T < Budget do
      begin
        S.Run(50);
        Inc(T, 50);
        K := IntToHex(S.Cpu.Pc and $FFFFFFF0, 8);
        if S.Cpu.SysMode then K := 'SYS';
        Idx := Hits.IndexOf(K);
        if Idx < 0 then
          Idx := Hits.AddObject(K, TObject(PtrInt(0)));
        Hits.Objects[Idx] := TObject(PtrInt(Hits.Objects[Idx]) + 1);
      end;
      for Idx := 0 to Hits.Count - 1 do
        WriteLn('PROF ', Hits[Idx], ' ', PtrInt(Hits.Objects[Idx]));
      Hits.Free;
    end
    else if Cmd = 'cycsys' then
      SysDetail := Arg = 'on'
    else if Cmd = 'cyc' then
    begin
      { estimated cycles while a command runs; per-16-byte-pc user hot
        spots (user mode only), kernel lumped as SYS }
      P := Pos(' ', Arg);
      Budget := StrToInt64(Copy(Arg, 1, P - 1));
      S.TypeLine(Copy(Arg, P + 1, Length(Arg)));
      Hits := TStringList.Create;
      Hits.Sorted := True;
      Hits.Duplicates := dupIgnore;
      T := 0; CycU := 0; CycS := 0; StU := 0; StS := 0;
      while T < Budget do
      begin
        Inc(T);
        if S.Cpu.Halt then
        begin
          S.Run(1);
          Continue;
        end;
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
          if SysDetail then
            K := 'S' + IntToHex(SavePc and $FFFFFFC0, 8)
          else
            K := 'SYS';
        end
        else
        begin
          Inc(CycU, C1); Inc(StU);
          K := IntToHex(SavePc and $FFFFFFF0, 8);
        end;
        Idx := Hits.IndexOf(K);
        if Idx < 0 then
          Idx := Hits.AddObject(K, TObject(PtrInt(0)));
        Hits.Objects[Idx] := TObject(PtrInt(Hits.Objects[Idx]) + C1);
        S.Run(1);
      end;
      for Idx := 0 to Hits.Count - 1 do
        WriteLn('CYC ', Hits[Idx], ' ', PtrInt(Hits.Objects[Idx]));
      WriteLn('CYCTOTAL user steps ', StU, ' cycles ', CycU,
        ' sys steps ', StS, ' cycles ', CycS);
      Hits.Free;
    end
    else if Cmd = 'cycb' then
    begin
      { cycb BUDGET PCHEX [KEY]: a program that owns the machine (no
        user/system split): estimated cycles over BUDGET steps, frames =
        times the pc reaches PCHEX, KEY pressed again at every frame;
        per-16-byte pc buckets }
      P := Pos(' ', Arg);
      Budget := StrToInt64(Copy(Arg, 1, P - 1));
      K := Copy(Arg, P + 1, Length(Arg));
      P := Pos(' ', K);
      if P > 0 then
      begin
        L := Copy(K, P + 1, Length(K));
        K := Copy(K, 1, P - 1);
      end
      else
        L := '';
      SavePc := LongWord(StrToInt('$' + K));
      Hits := TStringList.Create;
      Hits.Sorted := True;
      Hits.Duplicates := dupIgnore;
      T := 0; CycU := 0; StU := 0; C1 := 0;
      while T < Budget do
      begin
        Inc(T);
        if S.Cpu.Halt then
        begin
          S.Run(1);
          Continue;
        end;
        if S.Cpu.Pc = SavePc then
        begin
          Inc(StU);
          if (L <> '') and not S.Kbd.KeyPending then
            S.Kbd.Press(Char(ScanCode(L[1])));
        end;
        Op1 := 0; Op2 := 0;
        try
          Idx := S.Cpu.Pc;
          Op1 := S.Cpu.FetchW;
          Op2 := S.Cpu.FetchW;
        except
        end;
        S.Cpu.Pc := LongWord(Idx);
        C1 := EstCycles(Op1, Op2);
        Inc(CycU, C1);
        K := IntToHex(LongWord(Idx) and $FFFFFFF0, 8);
        Idx := Hits.IndexOf(K);
        if Idx < 0 then
          Idx := Hits.AddObject(K, TObject(PtrInt(0)));
        Hits.Objects[Idx] := TObject(PtrInt(Hits.Objects[Idx]) + C1);
        S.Run(1);
      end;
      for Idx := 0 to Hits.Count - 1 do
        WriteLn('CYC ', Hits[Idx], ' ', PtrInt(Hits.Objects[Idx]));
      WriteLn('CYCB steps ', T, ' cycles ', CycU, ' frames ', StU);
      Hits.Free;
    end
    else if Cmd = 'flushfd' then
    begin
      AssignFile(G, Arg);
      Rewrite(G, 1);
      BlockWrite(G, S.Hdc.Floppy.Image[0], Length(S.Hdc.Floppy.Image));
      CloseFile(G);
      WriteLn('flushed floppy to ', Arg);
    end
    else if Cmd = 'flush' then
      FlushHd(S, Arg)
    else if Cmd = 'cmd' then
    begin
      S.TypeLine(Arg);
      S.WaitFor('# ', Arg, 3000000000);
      T := S.TotalSteps - S.EnterStep;
      WriteLn('STEPS ', Arg, ' = ', T);
    end
    else
      WriteLn('unknown script command: ', L);
  end;
  CloseFile(F);
end.

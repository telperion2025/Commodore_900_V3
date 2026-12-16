{$mode objfpc}{$H+}{$B+}
program mkcoldrelay;

{ Build-and-benchmark gate for Cold Relay, the sector/portal-engine
  shooter (Commodore_900_software own/coldrelay). Derived from
  tools/mkgemmouse.pas (same session/typing machinery and the same
  real Coherent `build` of a hi-res dev system). After the build it
  mounts the sources floppy, compiles the game with Coherent's OWN cc,
  and runs three benchmarks of N frames each (render only, blit only,
  render + blit). The game marks its start, every frame and its end
  with close() on unopened descriptors 90/91/92; this harness
  timestamps every user-mode close trap in emulated instructions
  (steps) and reports steps per frame. Then it plays a few keys
  interactively and dumps the hi-res bitmap as PBM.

  usage: mkcoldrelay SRC_FLOPPY [--verbose] [--frames N] }

{ House conventions: [C]/[S]/[TBD] evidence marks; the typing
  protocol and the live space scan-code check below come from the
  proven 5c login suite in this repo (kept verbatim from
  mkcoherent.pas). }



uses
  SysUtils, Classes, C900P.Cpu.K, C900P.Cpu, C900P.Board, C900P.Machine,
  C900P.Cio, C900P.Scc, C900P.Hdc, C900P.Video.Hires, C900P.Keyboard;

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
    Steps: Int64;       { every TapStep, for the benchmark clock }
    Marks: array of Int64;     { step of each user-mode close trap }
    MarkFd: array of LongInt;  { r7 at that trap (first argument?) }
    Profiling: Boolean;        { sample the user-mode pc every step }
    Hist: array of LongWord;   { 64K buckets by pc offset }
    KernelSteps: Int64;        { steps in system mode while profiling }
    CHist: array of Int64;     { estimated user cycles by 16-byte pc bucket }
    KHist: array of Int64;     { kernel cycles by 16-byte bucket of seg:off }
    KernelCyc: Int64;          { estimated kernel cycles while profiling }
    CycArm: LongInt;           { zero the cycle profile at this mark (skip start-up) }
    MulDiv: array[0..3] of Int64;  { MULTL MULT DIVL DIV executed }
    Cyc: Int64;                    { estimated cycles while profiling }
    MarkCyc: array of Int64;       { Cyc at each close mark }
    constructor Create(const ARomLo, ARomHi, AHdPath, AFloppyPath: string;
      AVerbose: Boolean);
    procedure TapStep;
    procedure CountMulDiv;
    procedure CountCycles;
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

{ Approximate Z8001 cycle cost of the instruction at the pc, from the
  Z8000 CPU technical manual timing tables (segmented mode, no memory
  wait states). The emulator itself counts instructions, not cycles;
  this is an ESTIMATE (shared with the maze
  thread's mzrun) for real-speed frame rates [TBD: no hardware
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

{ the Z8000's multiply and divide take tens to hundreds of cycles
  where most instructions take 4-14: count them so the benchmark can
  give a cycle estimate, not just instructions. Opcode high byte with
  the addressing-mode bits masked: $18 MULTL, $19 MULT, $1A DIVL,
  $1B DIV. }
procedure TSession.CountMulDiv;
var
  Phys: LongWord;
  Sup: Boolean;
  Hi: Byte;
begin
  if Cpu.Halt then
    Exit;
  Sup := False;
  Phys := Board.Xlate(Cpu.Pc, True, False, Sup);
  if Sup or (Phys >= MEM_SIZE) then
    Exit;
  Hi := Cpu.Mem^[Phys] and $3F;
  if (Hi >= $18) and (Hi <= $1B) then
    Inc(MulDiv[Hi - $18]);
end;

{ every step's estimated cycles (user and kernel alike, EstCycles
  above), so frame cost between two close marks is in cycles }
procedure TSession.CountCycles;
var
  SavePc: LongWord;
  Op1, Op2: Word;
  C1: LongInt;
begin
  if Cpu.Halt then
    Exit;
  SavePc := Cpu.Pc;
  try
    Op1 := Cpu.FetchW;
    Op2 := Cpu.FetchW;
  except
    Op1 := 0;
    Op2 := 0;
  end;
  Cpu.Pc := SavePc;
  C1 := EstCycles(Op1, Op2);
  Inc(Cyc, C1);
  if Cpu.SysMode then
  begin
    Inc(KernelCyc, C1);
    if Length(KHist) > 0 then
      Inc(KHist[(SavePc shr 4) and $7FFFF], C1);
  end
  else if Length(CHist) > 0 then
    Inc(CHist[(SavePc and $FFFF) shr 4], C1);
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
  { benchmark clock: Cold Relay's plsync() is close(90 + k); log the
    step of every user-mode close (V7 call 6) trap }
  if (Cpu.TrapReq = 3) and (not Cpu.SysMode) and
     ((Cpu.TrapOpWord and 255) = 6) then
  begin
    SetLength(Marks, Length(Marks) + 1);
    Marks[High(Marks)] := Steps;
    SetLength(MarkFd, Length(MarkFd) + 1);
    MarkFd[High(MarkFd)] := Cpu.Rw(7);
    SetLength(MarkCyc, Length(MarkCyc) + 1);
    MarkCyc[High(MarkCyc)] := Cyc;
    if (CycArm > 0) and (Length(Marks) = CycArm) and (Length(CHist) > 0) then
    begin
      FillChar(CHist[0], Length(CHist) * SizeOf(Int64), 0);
      if Length(KHist) > 0 then
        FillChar(KHist[0], Length(KHist) * SizeOf(Int64), 0);
      KernelCyc := 0;
    end;
  end;
  Inc(Steps);
  if Profiling then
  begin
    if Cpu.SysMode then
      Inc(KernelSteps)
    else
      Inc(Hist[Cpu.Pc and $FFFF]);
    CountMulDiv;
    CountCycles;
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

{ a shell line with any character the C900 keyboard can type (Shift
  and Ctrl wrapped by C900P.Keyboard.KeyEvents), Enter at the end }
procedure TypeAny(S: TSession; const Line: string);
var
  I, J, N: LongInt;
  Ev: TKeyEvents;
  Ch: Char;
begin
  S.LineMark := Length(S.Console);
  for I := 1 to Length(Line) + 1 do
  begin
    if I <= Length(Line) then
      Ch := Line[I]
    else
      Ch := #13;
    if not KeyEvents(Ch, Ev) then
      Die('cannot type character ' + IntToStr(Ord(Ch)));
    for J := 0 to High(Ev) do
    begin
      SendEvent(S.Kbd, Ev[J]);
      N := 0;
      repeat
        S.TapStep;
        Inc(N);
      until (not S.Kbd.KeyPending) or (N >= CONSUME_STEPS);
      { settle after EVERY event, modifier makes/breaks included, as
        C900P.Keyboard.TKeyFeeder does }
      S.Run(SETTLE_STEPS);
    end;
  end;
  if S.Verbose then
    WriteLn('  typed: ', Line);
end;

procedure FlushFloppy(S: TSession; const Path: string);
begin
  DumpFile(Path, @S.Hdc.Floppy.Image[0], Length(S.Hdc.Floppy.Image));
  WriteLn('  flushed floppy medium: ', Path);
end;

{ one raw key to a program that has the console in RAW mode: no Enter }
procedure PressKey(S: TSession; Ch: Char; Settle: LongWord);
var
  Code, N: LongInt;
begin
  Code := ScanCode(Ch);
  if Code < 0 then
    Die('cannot press character ' + IntToStr(Ord(Ch)));
  S.Kbd.Press(Char(Code));
  N := 0;
  repeat
    S.TapStep;
    Inc(N);
  until (not S.Kbd.KeyPending) or (N >= CONSUME_STEPS);
  S.Run(Settle);
end;

function Fmt(V: Int64): string;
begin
  Result := IntToStr(V);
end;

{ run "coldrelay MODE N" and report steps per frame from the close
  marks; returns the average steps per frame }
{ the binary the benchmarks run: coldrelay, then coldrelayhd }
var
  BenchBin: string = 'coldrelay';

function Bench(S: TSession; const Mode, Label_: string; N: LongInt;
  Size: LongInt = -1): Int64;
var
  First, I, Frames: LongInt;
  D, Mn, Mx, Sum, Avg, T0, Cyc: Int64;
  WasProf: Boolean;
  Line: string;
begin
  First := Length(S.Marks);
  T0 := S.Steps;
  for I := 0 to 3 do
    S.MulDiv[I] := 0;
  WasProf := S.Profiling;
  if not WasProf then
  begin
    SetLength(S.Hist, 65536);
    S.Profiling := True;
  end;
  if Size >= 0 then
    S.TypeLine(BenchBin + ' ' + Mode + ' ' + IntToStr(N) + ' ' + IntToStr(Size))
  else
    S.TypeLine(BenchBin + ' ' + Mode + ' ' + IntToStr(N));
  S.WaitFor('# ', 'the ' + Label_ + ' benchmark', 3000000000);
  { marks: start, N frame ends, run end (and possibly closes from
    exit after that) }
  if not WasProf then
    S.Profiling := False;
  Frames := Length(S.Marks) - First - 2;
  WriteLn('  [bench ', Label_, '] close traps seen: ',
    Length(S.Marks) - First, ' (want ', N + 2, '), run took ',
    S.Steps - T0, ' steps');
  if Length(S.Marks) > First then
  begin
    WriteLn('  [bench ', Label_, '] first close r7 values:');
    Line := '';
    for I := First to First + 3 do
      if I < Length(S.Marks) then
        Line := Line + ' ' + IntToStr(S.MarkFd[I]);
    WriteLn('   ', Line);
  end;
  if Frames < N then
  begin
    DumpScreen(S, 'FAIL-bench-' + Label_);
    Die('benchmark ' + Label_ + ' did not report ' + IntToStr(N) +
      ' frames (see the screen above)');
  end;
  Mn := High(Int64);
  Mx := 0;
  Sum := 0;
  Line := '';
  for I := 1 to N do
  begin
    D := S.Marks[First + I] - S.Marks[First + I - 1];
    if D < Mn then Mn := D;
    if D > Mx then Mx := D;
    Inc(Sum, D);
    Line := Line + ' ' + Fmt(D);
  end;
  Avg := Sum div N;
  { cycles: Z8000 data-sheet register-mode times for multiply/divide
    (MULTL 282, MULT 70, DIVL 744, DIV 107, worst cases), 7.5 cycles
    for everything else (a mix of 4-cycle register and 7-14-cycle
    memory instructions). Counts cover the whole run incl. startup,
    so they are spread over the frames as an upper bound. }
  { real-hardware estimate: per-instruction Z8001 timings summed
    between the frame marks, kernel /dev/mem copy included }
  Cyc := (S.MarkCyc[First + N] - S.MarkCyc[First]) div N;
  WriteLn('CYCLES ', Label_, ' per frame: multl=', S.MulDiv[0] div N,
    ' mult=', S.MulDiv[1] div N, ' divl=', S.MulDiv[2] div N,
    ' div=', S.MulDiv[3] div N, ' est cycles=', Cyc, ' (',
    FormatFloat('0.0', Cyc / Avg), '/step); fps at 6 MHz = ',
    FormatFloat('0.00', 6000000.0 / Cyc), ', at 10 MHz = ',
    FormatFloat('0.00', 10000000.0 / Cyc));
  WriteLn('  [bench ', Label_, '] steps per frame:', Line);
  WriteLn('BENCH ', Label_, ' frames=', N, ' avg=', Avg, ' min=', Mn,
    ' max=', Mx, ' steps/frame; at 1.0 MIPS = ',
    FormatFloat('0.00', 1000000.0 / Avg), ' fps');
  Result := Avg;
end;

{ the view area and the status strip (rows 150..512) as base64 of a gzip-free PBM: the CI
  log is the only artifact route the dev sandbox can read }
procedure LogView(S: TSession; const Tag: string);
const
  B64: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
var
  Y0, Y1, N, I, V, Col: LongInt;
  Buf: array of Byte;
  Line: string;
begin
  Y0 := 150;
  Y1 := 512;
  N := (Y1 - Y0) * 128;
  SetLength(Buf, N + 2);
  Move(THiResConsole(S.Board.Video).Vram^[Y0 * 128], Buf[0], N);
  Buf[N] := 0;
  Buf[N + 1] := 0;
  WriteLn('VIEW-BEGIN ', Tag, ' ', Y0, ' ', Y1);
  Line := '';
  Col := 0;
  I := 0;
  while I < N do
  begin
    V := (Buf[I] shl 16) or (Buf[I + 1] shl 8) or Buf[I + 2];
    Line := Line + B64[((V shr 18) and 63) + 1] + B64[((V shr 12) and 63) + 1]
      + B64[((V shr 6) and 63) + 1] + B64[(V and 63) + 1];
    Inc(I, 3);
    Inc(Col);
    if Col = 30 then
    begin
      WriteLn('VIEW ', Line);
      Line := '';
      Col := 0;
    end;
  end;
  if Line <> '' then
    WriteLn('VIEW ', Line);
  WriteLn('VIEW-END ', Tag, ' ', N);
end;

{ the profile of the last benchmark: top pc offsets, and the code
  segment they fall in (match against nm.txt) }
procedure DumpProfile(S: TSession; const Tag: string);
var
  I, J, Best: LongInt;
  Total: Int64;
  Used: array of Boolean;
begin
  Total := 0;
  for I := 0 to High(S.Hist) do
    Inc(Total, S.Hist[I]);
  WriteLn('PROFILE ', Tag, ' user=', Total, ' kernel=', S.KernelSteps);
  SetLength(Used, Length(S.Hist));
  for J := 1 to 120 do
  begin
    Best := -1;
    for I := 0 to High(S.Hist) do
      if (not Used[I]) and (S.Hist[I] > 0) then
        if (Best < 0) or (S.Hist[I] > S.Hist[Best]) then
          Best := I;
    if Best < 0 then
      Break;
    Used[Best] := True;
    WriteLn('PC ', IntToHex(Best, 4), ' ', S.Hist[Best]);
  end;
end;

{ estimated cycles by 16-byte pc bucket, hottest first, plus the
  kernel total: where a frame's real time goes }
procedure DumpCycles(S: TSession; const Tag: string; N: LongInt);
var
  I, J, Best: LongInt;
  Total: Int64;
  Used: array of Boolean;
begin
  Total := 0;
  for I := 0 to High(S.CHist) do
    Inc(Total, S.CHist[I]);
  WriteLn('CYCPROF ', Tag, ' per frame: user=', Total div N, ' kernel=',
    S.KernelCyc div N);
  SetLength(Used, Length(S.CHist));
  for J := 1 to 250 do
  begin
    Best := -1;
    for I := 0 to High(S.CHist) do
      if (not Used[I]) and (S.CHist[I] > 0) then
        if (Best < 0) or (S.CHist[I] > S.CHist[Best]) then
          Best := I;
    if Best < 0 then
      Break;
    Used[Best] := True;
    WriteLn('CYCPC ', IntToHex(Best * 16, 4), ' ', S.CHist[Best] div N);
  end;
  { the kernel's share, by segment:offset }
  if Length(S.KHist) = 0 then
    Exit;
  SetLength(Used, 0);
  SetLength(Used, Length(S.KHist));
  for J := 1 to 60 do
  begin
    Best := -1;
    for I := 0 to High(S.KHist) do
      if (not Used[I]) and (S.KHist[I] > 0) then
        if (Best < 0) or (S.KHist[I] > S.KHist[Best]) then
          Best := I;
    if Best < 0 then
      Break;
    Used[Best] := True;
    WriteLn('KCYCPC ', IntToHex(Best shr 12, 2), ':', IntToHex((Best and $FFF) * 16, 4),
      ' ', S.KHist[Best] div N);
  end;
end;

procedure StartCycles(S: TSession);
var
  I: LongInt;
begin
  SetLength(S.CHist, 4096);
  for I := 0 to High(S.CHist) do
    S.CHist[I] := 0;
  SetLength(S.KHist, $80000);
  for I := 0 to High(S.KHist) do
    S.KHist[I] := 0;
  S.KernelCyc := 0;
end;

procedure StartProfile(S: TSession);
var
  I: LongInt;
begin
  SetLength(S.Hist, 65536);
  for I := 0 to High(S.Hist) do
    S.Hist[I] := 0;
  S.KernelSteps := 0;
  S.Profiling := True;
end;

var
  SrcPath, RomLo, RomHi, Vol1, Vol2, Vol3, Files: string;
  S: TSession;
  Blocks, Frames, I: LongInt;
  Ren, Bli, Dit, Wri, Both: Int64;
  Keys: string;

begin
  RomLo := 'assets/roms/EPROM_C_900_boot-L_V_1.0.bin';
  RomHi := 'assets/roms/EPROM_C_900_boot-H_V_1.0.bin';
  Vol1 := 'assets/Coherent.0.7.3.Vol1.Hi.Res.bin';
  Vol2 := 'assets/Coherent.0.7.3.Vol2.bin';
  Vol3 := 'assets/Coherent.0.7.3.Vol3.bin';
  Blocks := 41616; { ST225 geometry, as mksysdisk }
  Frames := 16;
  if ParamCount < 1 then
  begin
    WriteLn('usage: mkcoldrelay SRC_FLOPPY [--verbose] [--frames N]');
    Halt(2);
  end;
  SrcPath := ParamStr(1);
  if FindCmdLineSwitch('verbose') then
    VerboseFlag := True;
  for I := 2 to ParamCount - 1 do
    if ParamStr(I) = '--frames' then
      Frames := StrToInt(ParamStr(I + 1));
  Files := GetEnvironmentVariable('CR_FILES');
  if Files = '' then
    Files := 'crmain.c crrend.c crplat.c crmap.c crtab.c crworld.c crthing.c crspr.c crblit.s crwp.s';
  if not FileExists(RomLo) then
    Die('boot EPROM (low) not found - run tools/fetch_roms.sh');
  if not FileExists(Vol3) then
    Die('Vol3 image not found: ' + Vol3);
  if not FileExists(SrcPath) then
    Die('sources floppy not found: ' + SrcPath);

  WriteLn('[1] SESSION A - boot Vol1 and run the real build');
  MakeBlankFile('blank-hd.img', Blocks);
  S := TSession.Create(RomLo, RomHi, 'blank-hd.img', Vol1, VerboseFlag);
  S.BootToShell;
  LoginRoot(S);
  S.TypeLine('build');
  S.WaitScreen('destroy all data', 'the build warning');
  S.TypeLine('');
  WaitScreenBudget(S, 'Hit the reset key',
    'the bad-block check and mkfs', 2000000000);
  FlushHd(S, 'build-hd.img');

  WriteLn('[2] SESSION B - reboot from the built hard disk, feed Vol2/Vol3');
  S.Free;
  S := TSession.Create(RomLo, RomHi, 'build-hd.img', '', VerboseFlag);
  BootToPrompt(S, 'Insert volume 2', 'the hd boot and build resume');
  SwapFloppy(S, Vol2);
  S.TypeLine('');
  WaitScreenBudget(S, 'Insert volume 3', 'the Vol2 read', 3000000000);
  SwapFloppy(S, Vol3);
  S.TypeLine('');
  S.WaitFor('# ', 'the Vol3 read and build completion', 3000000000);

  WriteLn('[3] compile Cold Relay with Coherent cc');
  SwapFloppy(S, SrcPath);
  S.TypeLine('/etc/mount /dev/fd1 /f0');
  S.WaitFor('# ', 'the mount of the sources floppy', 100000000);
  { build on the hard disk: the objects and cc's temporaries no longer
    fit on the sources floppy (a full floppy truncated crblit.o) }
  S.TypeLine('mkdir /cr');
  S.WaitFor('# ', 'mkdir /cr', 200000000);
  TypeAny(S, 'cp /f0/*.c /f0/*.h /f0/*.s /cr');
  S.WaitFor('# ', 'copy sources to the hard disk', 600000000);
  S.TypeLine('cd /cr');
  S.WaitFor('# ', 'cd /cr', 200000000);
  S.TypeLine('ls -l');
  S.WaitFor('# ', 'ls -l', 200000000);
  DumpScreen(S, 'C-ls');
  I := Length(S.Marks);
  { -i: separate code and data spaces; code, data and bss together
    have outgrown the small model's one 64 KB segment }
  S.TypeLine('cc -i ' + Files);
  S.WaitFor('# ', 'the Coherent cc compile of Cold Relay', CC_TIMEOUT);
  DumpScreen(S, 'C-cc');
  S.TypeLine('mv l.out /bin/coldrelay');
  S.WaitFor('# ', 'mv l.out', 200000000);
  if Pos('mv: l.out', THiResConsole(S.Board.Video).KernelText) > 0 then
  begin
    DumpScreen(S, 'FAIL-cc');
    Die('cc produced no l.out (see the cc output above)');
  end;
  S.TypeLine('ls -l /bin/coldrelay');
  S.WaitFor('# ', 'ls coldrelay', 200000000);
  DumpScreen(S, 'C-size');
  { the compiler's own assembly, for tuning the hot loops }
  TypeAny(S, 'cc -S crplat.c');
  RunQuiet(S, 400000000, 'C-asm1');
  TypeAny(S, 'cc -S crrend.c');
  RunQuiet(S, 400000000, 'C-asm2');
  TypeAny(S, 'nm /bin/coldrelay > nm.txt');
  RunQuiet(S, 100000000, 'C-nm');
  { nm gives up past its symbol limit: the globals alone, and the
    binary itself for the CI to read the symbol table }
  TypeAny(S, 'nm -g /bin/coldrelay > nmg.txt');
  RunQuiet(S, 100000000, 'C-nmg');
  { the kernel's symbols, to read the KCYCPC buckets }
  TypeAny(S, 'nm -n /coherent > knm.txt');
  RunQuiet(S, 100000000, 'C-knm');
  { the CI reads these back from the floppy image }
  S.TypeLine('cp nm.txt nmg.txt knm.txt crplat.s crrend.s /f0; cp /bin/coldrelay /f0/crbin');
  S.WaitFor('# ', 'copy outputs to the floppy', 600000000);
  S.TypeLine('df');
  S.WaitFor('# ', 'df', 200000000);
  DumpScreen(S, 'C-df');
  S.TypeLine('sync');
  S.WaitFor('# ', 'sync', 200000000);
  DumpScreen(S, 'C-asm');
  FlushFloppy(S, 'src-after.img');

  WriteLn('[4] benchmarks, ', Frames, ' frames each');
  StartProfile(S);
  Ren := Bench(S, 'r', 'render', Frames);
  S.Profiling := False;
  DumpProfile(S, 'render');
  Bli := Bench(S, 'w', 'blit', Frames);
  Dit := Bench(S, 'd', 'dither', Frames);
  Wri := Bench(S, 'k', 'write', Frames);
  { the frame mark alone (no render, no blit): what the kernel costs
    a frame whatever the game does }
  StartCycles(S);
  S.CycArm := Length(S.Marks) + 1;
  Bench(S, 'z', 'sync', Frames);
  DumpCycles(S, 'sync', Frames);
  SetLength(S.CHist, 0);
  SetLength(S.KHist, 0);
  S.CycArm := 0;
  StartCycles(S);
  S.CycArm := Length(S.Marks) + 1;     { the run's start mark }
  Both := Bench(S, 'b', 'frame', Frames);
  DumpCycles(S, 'frame', Frames);
  SetLength(S.CHist, 0);
  S.CycArm := 0;
  DumpPbm(S, 'coldrelay-bench.pbm');
  LogView(S, 'bench');
  WriteLn('SUMMARY steps/frame: render=', Ren, ' blit=', Bli,
    ' (dither=', Dit, ' write=', Wri, ') render+blit=', Both);
  { the smaller view sizes (game keys - and =): full frame and the
    render alone at each, so the fps per size is measured, not guessed }
  for I := 1 to 4 do
  begin
    Bench(S, 'r', 'render-size' + IntToStr(I), Frames, I);
    if I = 4 then
    begin
      StartCycles(S);
      S.CycArm := Length(S.Marks) + 1;
    end;
    Bench(S, 'b', 'frame-size' + IntToStr(I), Frames, I);
    if I = 4 then
    begin
      DumpCycles(S, 'frame-size4', Frames);
      SetLength(S.CHist, 0);
      S.CycArm := 0;
    end;
  end;
  S.TypeLine('coldrelay b 1 4');
  S.WaitFor('# ', 'the size-4 frame', 3000000000);
  LogView(S, 'bench-size4');

  WriteLn('[5] play: look through the booth window, climb the stairs, the corridor');
  { the test mode: the world moves one tick per key, so the host's
    run of the same keys gives the same frames }
  S.TypeLine('coldrelay t');
  S.Run(40000000);
  DumpPbm(S, 'coldrelay-play-0.pbm');
  LogView(S, 'play-start');
  Keys := 'aaaaaaaa';
  for I := 1 to Length(Keys) do
    PressKey(S, Keys[I], 6000000);
  DumpPbm(S, 'coldrelay-play-1.pbm');
  LogView(S, 'play-window');
  Keys := 'ddddddddwwwwddddddddwwwwwwwwwwww';
  for I := 1 to Length(Keys) do
    PressKey(S, Keys[I], 6000000);
  DumpPbm(S, 'coldrelay-play-2.pbm');
  LogView(S, 'play-hall');
  Keys := 'aaaaaaaaaaaaaaaawwwwwwwwwwwwddddddddwwwwwwwwwwwwwwwwww';
  for I := 1 to Length(Keys) do
    PressKey(S, Keys[I], 6000000);
  LogView(S, 'play-corridor');
  { the smaller view sizes in play (key -), checked against the host }
  PressKey(S, '-', 6000000);
  PressKey(S, '-', 6000000);
  LogView(S, 'play-size2');
  PressKey(S, '-', 6000000);
  PressKey(S, '-', 6000000);
  LogView(S, 'play-size4');
  PressKey(S, 'q', 2000000);
  WaitScreenBudget(S, 'coldrelay: x=', 'the coldrelay exit report',
    100000000);
  DumpScreen(S, 'D-play');
  { every wall's parameter block in the window view, for a diff
    against the host's C wall() }
  TypeAny(S, 'coldrelay x > wdbg.txt');
  S.Run(40000000);
  Keys := 'aaaaaaaa';
  for I := 1 to Length(Keys) do
    PressKey(S, Keys[I], 6000000);
  S.Run(20000000);
  LogView(S, 'xrun-window');
  PressKey(S, 'q', 2000000);
  S.WaitFor('# ', 'the wall debug run', 200000000);
  S.TypeLine('cp wdbg.txt /f0');
  S.WaitFor('# ', 'copy wdbg.txt', 200000000);
  S.TypeLine('sync');
  S.WaitFor('# ', 'sync', 200000000);
  FlushFloppy(S, 'src-after.img');
  WriteLn('[6] the HD build (crhdcfg.h as crcfg.h: 256x80, columns half as wide) as coldrelayhd');
  S.TypeLine('cd /cr');
  S.WaitFor('# ', 'cd /cr', 200000000);
  S.TypeLine('mkdir /crhd');
  S.WaitFor('# ', 'mkdir /crhd', 200000000);
  TypeAny(S, 'cp *.c *.h *.s /crhd');
  S.WaitFor('# ', 'copy to /crhd', 600000000);
  S.TypeLine('cp crhdcfg.h /crhd/crcfg.h');
  S.WaitFor('# ', 'crhdcfg.h', 200000000);
  S.TypeLine('cd /crhd');
  S.WaitFor('# ', 'cd /crhd', 200000000);
  S.TypeLine('cc -i ' + Files);
  S.WaitFor('# ', 'the Coherent cc compile of the HD build', CC_TIMEOUT);
  DumpScreen(S, 'H-cc');
  S.TypeLine('mv l.out /bin/coldrelayhd');
  S.WaitFor('# ', 'mv l.out (HD)', 200000000);
  if Pos('mv: l.out', THiResConsole(S.Board.Video).KernelText) > 0 then
  begin
    DumpScreen(S, 'FAIL-cc-hd');
    Die('cc -DCRHD produced no l.out (see the cc output above)');
  end;
  S.TypeLine('ls -l /bin/coldrelay /bin/coldrelayhd');
  S.WaitFor('# ', 'ls coldrelayhd', 200000000);
  DumpScreen(S, 'H-size');
  BenchBin := 'coldrelayhd';
  StartProfile(S);
  Bench(S, 'r', 'hd-render', Frames);
  S.Profiling := False;
  Bench(S, 'w', 'hd-blit', Frames);
  StartCycles(S);
  S.CycArm := Length(S.Marks) + 1;
  Bench(S, 'b', 'hd-frame', Frames);
  DumpCycles(S, 'hd-frame', Frames);
  SetLength(S.CHist, 0);
  S.CycArm := 0;
  LogView(S, 'hd-bench');
  S.TypeLine('coldrelayhd t');
  S.Run(40000000);
  LogView(S, 'hd-play-start');
  Keys := 'aaaaaaaa';
  for I := 1 to Length(Keys) do
    PressKey(S, Keys[I], 6000000);
  LogView(S, 'hd-play-window');
  Keys := 'ddddddddwwwwddddddddwwwwwwwwwwww';
  for I := 1 to Length(Keys) do
    PressKey(S, Keys[I], 6000000);
  LogView(S, 'hd-play-hall');
  Keys := 'aaaaaaaaaaaaaaaawwwwwwwwwwwwddddddddwwwwwwwwwwwwwwwwww';
  for I := 1 to Length(Keys) do
    PressKey(S, Keys[I], 6000000);
  LogView(S, 'hd-play-corridor');
  PressKey(S, 'q', 2000000);
  S.WaitFor('# ', 'the coldrelayhd exit', 200000000);
  { coldrelay h hands over to /bin/coldrelayhd }
  S.TypeLine('coldrelay h');
  S.Run(60000000);
  LogView(S, 'hd-handoff');
  PressKey(S, 'q', 2000000);
  S.WaitFor('# ', 'the coldrelay h exit', 200000000);
  WriteLn('PASS: Cold Relay built by Coherent cc, benchmarked and played');
end.

{$mode objfpc}{$H+}{$B+}
program c900p;

{ Command-line entry point (ports c900/cli.py). Boots a machine config
  and runs a fixed number of board steps, then optionally prints the SCC
  console transcript and the final PC.

  Batch (Python cli.py parity):
    c900p [--config server|hires|lores] [--rom INTERLEAVED_32K]
          [--rom-lo PATH --rom-hi PATH] [--hd PATH] [--fd PATH]
          [--ram-kb N] [--steps N] [--console] [--trace] [--cpu-clock MHZ]

  Interactive (the fast local run): live keyboard -> C900 scan codes ->
  CIO1, console transcript streamed as it is produced.  Ctrl-D quits.
    c900p --interactive [--config ...] [--rom ...] [--hd ...] [--fd ...]
          [--ram-kb N] [--chunk N] [--cpu-clock MHZ]

  Defaults when the files exist: --hd assets/Coherent.0.7.3.Vol1.Hi.Res.bin,
  --rom-lo/--rom-hi assets/roms/EPROM_C_900_boot-{L,H}_V_1.0.bin.
  The ROM pair is interleaved into the 32 KB read-only window (even bytes
  from boot-H, odd from boot-L; see C900P.Loader). }

uses
  SysUtils, Classes, Crt,
  C900P.Cpu.K in 'C900P.Cpu.K.pas',
  C900P.Cpu in 'C900P.Cpu.pas',
  C900P.Bus in 'C900P.Bus.pas',
  C900P.Board in 'C900P.Board.pas',
  C900P.Machine in 'C900P.Machine.pas',
  C900P.Cio in 'C900P.Cio.pas',
  C900P.Scc in 'C900P.Scc.pas',
  C900P.Hdc in 'C900P.Hdc.pas',
  C900P.Video.Hires in 'C900P.Video.Hires.pas',
  C900P.Video.Lores in 'C900P.Video.Lores.pas'
  {$IFDEF HAS_SDL}
  , C900P.Sdl in 'C900P.Sdl.pas'
  {$ENDIF}
  ;

const
  DefaultHd    = 'assets/Coherent.0.7.3.Vol1.Hi.Res.bin';
  DefaultRomLo = 'assets/roms/EPROM_C_900_boot-L_V_1.0.bin';
  DefaultRomHi = 'assets/roms/EPROM_C_900_boot-H_V_1.0.bin';

var
  Config, RomPath, RomLo, RomHi, Hd, Fd: string;
  RamKb: Integer;
  Steps, Chunk: LongWord;
  CpuClockMhz: Double;
  DoConsole, DoTrace, DoInteractive, DoScreen: Boolean;
  InputMode: string;
  Swaps: array of string;
  SwapIdx: Integer;
  TermCols, TermRows: Integer;
  C: TCore;
  B: TBoard;
  I: LongWord;

procedure Usage;
begin
  WriteLn('usage: c900p [--config server|hires|lores] [--rom PATH]');
  WriteLn('           [--rom-lo PATH --rom-hi PATH] [--hd PATH] [--fd PATH]');
  WriteLn('           [--ram-kb N] [--steps N] [--console] [--trace]');
  WriteLn('           [--cpu-clock MHZ] [--screen]');
  WriteLn('  --screen     batch mode: print the decoded video screen at the end');
  WriteLn('       c900p --interactive [same machine opts] [--chunk N]');
  WriteLn('           [--input auto|scc|kbd] [--swap PATH]...');
  WriteLn('  --swap         extra floppy images; Ctrl-F in interactive mode');
  WriteLn('                 cycles the floppy medium through them');
  WriteLn('  --interactive  live input (Ctrl-D quits), console streams');
  WriteLn('  --input        auto = scc on server config, kbd on lores/hires');
  Halt(2);
end;

function NextVal(const Name: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to ParamCount do
    if (ParamStr(I) = Name) and (I < ParamCount) then
      Exit(ParamStr(I + 1));
  for I := 1 to ParamCount do
    if Copy(ParamStr(I), 1, Length(Name) + 1) = Name + '=' then
      Exit(Copy(ParamStr(I), Length(Name) + 2, MaxInt));
end;

function HasFlag(const Name: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to ParamCount do
    if ParamStr(I) = Name then
      Exit(True);
end;

{ C900 keyboard scan codes (kernel ktab, docs/07 s15.7 of the Python
  oracle; same table as tools/mksysdisk.pas).  The qwerty rows are not
  contiguous in ASCII, so case ranges would catch interloper letters. }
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

{ Repaint the video screen like a monitor, using raw ANSI escapes (crt's
  own window vars are unreliable on some platforms - avoid ClrScr/GotoXY).
  Lines are right-trimmed and clipped to TermCols; ESC[K clears each row. }
procedure PaintScreen(const T: string);
var
  Lines: TStringList;
  R: Integer;
  Line: string;
  MaxX: Integer;
begin
  MaxX := TermCols;
  if MaxX < 1 then
    MaxX := 80;
  Lines := TStringList.Create;
  try
    Lines.Text := T;
    for R := 0 to Lines.Count - 1 do
    begin
      if R >= TermRows then
        Break;
      Line := Lines[R];
      while (Line <> '') and (Line[Length(Line)] = ' ') do
        Delete(Line, Length(Line), 1);
      if Length(Line) > MaxX then
        SetLength(Line, MaxX);
      Write(#27'[' , IntToStr(R + 1), ';1H', Line, #27'[K');
    end;
    Flush(Output);
  finally
    Lines.Free;
  end;
end;

procedure ClearScreen;
begin
  Write(#27'[2J', #27'[H');
  Flush(Output);
end;

{ Run N board steps; with --trace, report a PC parked for 1M steps
  (CLI-side loop detection; the Python cpu.trace equivalent). }
procedure RunSteps(N: LongWord);
var
  J: LongWord;
  LastPc: LongWord;
  SamePc: LongWord;
begin
  LastPc := 0;
  SamePc := 0;
  for J := 1 to N do
  begin
    B.Step;
    if DoTrace then
    begin
      if C.Pc = LastPc then
        Inc(SamePc)
      else
      begin
        LastPc := C.Pc;
        SamePc := 0;
      end;
      if SamePc = 1000000 then
      begin
        WriteLn('c900p: trace: PC $', IntToHex(C.Pc, 6), ' parked 1M steps');
        SamePc := 0;
      end;
    end;
  end;
end;

{ Interactive mode: poll the host keyboard, map to scan codes, inject
  into the CIO1 keyboard channel, stream new console output.  Ctrl-D
  (byte $04) quits. }
procedure RunInteractive;
var
  Kbd: TZ8036CIO;
  Scc: TSccConsole;
  Hdc: THardDiskController;
  Vid: TObject;
  FontBase: LongWord;
  Mode: string;
  Ch: Char;
  Code: Integer;
  J: LongWord;
  T: string;
  LastLen: LongInt;
  Quit: Boolean;
  {$IFDEF HAS_SDL}
  SdlWin: TSdlWindow;
  UseSdl: Boolean;
  KeyCh: Char;
  KeySwap, KeyQuit: Boolean;
  {$ENDIF}

  procedure InjectChar(KCh: Char);
  begin
    if Mode = 'scc' then
      Scc.Send(KCh)
    else
    begin
      if (KCh >= 'A') and (KCh <= 'Z') then
        KCh := Chr(Ord(KCh) + 32);
      Code := ScanCode(KCh);
      if Code >= 0 then
        Kbd.Press(Char(Code));
    end;
  end;

  procedure SwapFloppyKey;
  begin
    if (Hdc = nil) or (Length(Swaps) = 0) then
      Exit;
    Hdc.Floppy.Load(Swaps[SwapIdx]);
    {$IFDEF HAS_SDL}
    if UseSdl then
    begin
      SwapIdx := (SwapIdx + 1) mod Length(Swaps);
      Exit;
    end;
    {$ENDIF}
    if Vid <> nil then
    begin
      Write(#27'[', IntToStr(TermRows), ';1H', 'c900p: floppy <- ',
        Swaps[SwapIdx], #27'[K');
      Flush(Output);
    end
    else
    begin
      WriteLn;
      WriteLn('c900p: floppy medium <- ', Swaps[SwapIdx]);
      Flush(Output);
    end;
    SwapIdx := (SwapIdx + 1) mod Length(Swaps);
  end;

begin
  { Input routing: on the server config there is no video console, so the
    Coherent getty listens on the serial line (main SCC chB, tty50) - feed
    it raw bytes.  On lores/hires the console keyboard is the CIO1 channel -
    feed scan codes.  --input overrides. }
  Mode := InputMode;
  if Mode = 'auto' then
  begin
    if Config = 'server' then
      Mode := 'scc'
    else
      Mode := 'kbd';
  end;
  Kbd := TZ8036CIO(B.Keyboard);
  Scc := TSccConsole(B.SccConsole);
  Hdc := THardDiskController(B.Hdc);
  SwapIdx := 0;
  Vid := B.Video;
  FontBase := $FFFFFFFF;
  if ((Mode = 'kbd') and (Kbd = nil)) or ((Mode = 'scc') and (Scc = nil)) then
  begin
    WriteLn('c900p: input device missing for --input ', Mode);
    Halt(2);
  end;
  {$IFDEF HAS_SDL}
  UseSdl := (Vid <> nil) and (Vid is THiResConsole);
  SdlWin := nil;
  if UseSdl then
    SdlWin := TSdlWindow.Create(1024, 800, 'Commodore 900 - hi-res monitor');
  {$ENDIF}
  if Vid <> nil then
  begin
    {$IFDEF HAS_SDL}
    if not UseSdl then
    {$ENDIF}
      ClearScreen;
  end
  else
  begin
    WriteLn('c900p: interactive mode (--input ', Mode, ') - Ctrl-D quits');
    Flush(Output);
  end;
  LastLen := 0;
  Quit := False;
  while not Quit do
  begin
<<<<<<< HEAD
=======
    Phase := 'keys';
    {$IFDEF HAS_SDL}
    if UseSdl then
    begin
      while SdlWin.Poll(KeyCh, KeySwap, KeyQuit) do
      begin
        if KeyQuit then
          Quit := True
        else if KeySwap then
          SwapFloppyKey
        else if KeyCh <> #0 then
          InjectChar(KeyCh);
      end;
    end
    else
    {$ENDIF}
>>>>>>> 5df44db (SDL2 hi-res monitor window for --interactive (opt-in: USE_SDL=1 ./build.sh, -dHAS_SDL, links libSDL2; default build unchanged, ANSI terminal display) - Esc quits, F1 swaps floppy, 1bpp framebuffer shown as monochrome RGB24)
    while KeyPressed do
    begin
      Ch := ReadKey;
      if Ch = #4 then
        Quit := True
      else if Ch = #6 then
        SwapFloppyKey
      else
        InjectChar(Ch);
    end;
    if Quit then
      Break;
    RunSteps(Chunk);
    if Vid <> nil then
    begin
<<<<<<< HEAD
      { monitor display: full-screen repaint of the video console }
=======
      { monitor display: hi-res shows the 1bpp framebuffer in an SDL
        window (HAS_SDL), otherwise repaint the decoded text screen }
      Phase := 'video';
>>>>>>> 5df44db (SDL2 hi-res monitor window for --interactive (opt-in: USE_SDL=1 ./build.sh, -dHAS_SDL, links libSDL2; default build unchanged, ANSI terminal display) - Esc quits, F1 swaps floppy, 1bpp framebuffer shown as monochrome RGB24)
      T := '';
      if Vid is THiResConsole then
      begin
        { re-scan every chunk: an early scan can latch a wrong base, and
          the kernel font only appears once the kernel is in RAM }
        FontBase := THiResConsole(Vid).LoadKernelFont(C.Mem, $A3AE6);
        if FontBase <> $FFFFFFFF then
          T := THiResConsole(Vid).KernelTextJoined
        else
          T := THiResConsole(Vid).TextJoined;
      end
      else if Vid is TLoresConsole then
        T := TLoresConsole(Vid).TextJoined;
<<<<<<< HEAD
      PaintScreen(T);
=======
      Phase := 'paint';
      {$IFDEF HAS_SDL}
      if UseSdl then
        SdlWin.Present1bpp(THiResConsole(Vid).Vram, SCANLINE)
      else
      {$ENDIF}
        PaintScreen(T);
>>>>>>> 5df44db (SDL2 hi-res monitor window for --interactive (opt-in: USE_SDL=1 ./build.sh, -dHAS_SDL, links libSDL2; default build unchanged, ANSI terminal display) - Esc quits, F1 swaps floppy, 1bpp framebuffer shown as monochrome RGB24)
    end
    else if B.SccConsole <> nil then
    begin
      { no video card (server config): stream the serial console }
      T := TSccConsole(B.SccConsole).Text;
      if Length(T) > LastLen then
      begin
        Write(Copy(T, LastLen + 1, Length(T) - LastLen));
        Flush(Output);
        LastLen := Length(T);
      end;
    end;
  end;
<<<<<<< HEAD
=======
  except
    on E: Exception do
    begin
      WriteLn(ErrOutput, 'c900p: crash in phase ', Phase, ': ', E.Message);
      raise;
    end;
  end;
  {$IFDEF HAS_SDL}
  if SdlWin <> nil then
    SdlWin.Free;
  {$ENDIF}
>>>>>>> 5df44db (SDL2 hi-res monitor window for --interactive (opt-in: USE_SDL=1 ./build.sh, -dHAS_SDL, links libSDL2; default build unchanged, ANSI terminal display) - Esc quits, F1 swaps floppy, 1bpp framebuffer shown as monochrome RGB24)
  if Vid <> nil then
    ClearScreen;
  WriteLn('final PC $', IntToHex(C.Pc, 6));
end;


var
  Img: array of Byte;
  Fs: TFileStream;
  N: Int64;
begin
  Config := 'server';
  RomPath := '';
  RomLo := '';
  RomHi := '';
  Hd := '';
  Fd := '';
  RamKb := 1024;
  Steps := 100000;
  Chunk := 200000;
  CpuClockMhz := 6.0;
  DoConsole := False;
  DoTrace := False;
  DoInteractive := False;
  InputMode := 'auto';
  TermCols := 80;
  TermRows := 24;
  if ParamCount > 0 then
  begin
    if (ParamStr(1) = '-h') or (ParamStr(1) = '--help') then
      Usage;
    Config := NextVal('--config');
    if Config = '' then
      Config := 'server';
    RomPath := NextVal('--rom');
    RomLo := NextVal('--rom-lo');
    RomHi := NextVal('--rom-hi');
    Hd := NextVal('--hd');
    Fd := NextVal('--fd');
    if Fd = '' then
      Fd := NextVal('--floppy');
    RamKb := StrToIntDef(NextVal('--ram-kb'), 1024);
    Steps := StrToIntDef(NextVal('--steps'), 100000);
    Chunk := StrToIntDef(NextVal('--chunk'), 200000);
    CpuClockMhz := StrToFloatDef(NextVal('--cpu-clock'), 6.0);
    DoConsole := HasFlag('--console');
    DoTrace := HasFlag('--trace');
    DoInteractive := HasFlag('--interactive');
    DoScreen := HasFlag('--screen');
    TermCols := StrToIntDef(NextVal('--termcols'), 80);
    TermRows := StrToIntDef(NextVal('--termrows'), 24);
    InputMode := NextVal('--input');
    if InputMode = '' then
      InputMode := 'auto';
    for I := 1 to ParamCount do
    begin
      if (ParamStr(I) = '--swap') and (I < ParamCount) then
      begin
        SetLength(Swaps, Length(Swaps) + 1);
        Swaps[High(Swaps)] := ParamStr(I + 1);
      end
      else if Copy(ParamStr(I), 1, 7) = '--swap=' then
      begin
        SetLength(Swaps, Length(Swaps) + 1);
        Swaps[High(Swaps)] := Copy(ParamStr(I), 8, MaxInt);
      end;
    end;
  end;
  if not ((Config = 'server') or (Config = 'hires') or (Config = 'lores')) then
  begin
    WriteLn('error: --config must be server, hires or lores');
    Usage;
  end;
  if not ((InputMode = 'auto') or (InputMode = 'scc') or (InputMode = 'kbd')) then
  begin
    WriteLn('error: --input must be auto, scc or kbd');
    Usage;
  end;
  if Hd = '' then
  begin
    if FileExists(DefaultHd) then
      Hd := DefaultHd;
  end;
  if (RomPath = '') and (RomLo = '') and FileExists(DefaultRomLo) and
     FileExists(DefaultRomHi) then
  begin
    RomLo := DefaultRomLo;
    RomHi := DefaultRomHi;
  end;
  MakeMachine(Config, C, B, Hd, Fd, RomLo, RomHi, RamKb);
  B.CpuClockHz := Round(CpuClockMhz * 1000000);
  C.Trace := DoTrace;
  if RomPath <> '' then
  begin
    try
      Fs := TFileStream.Create(RomPath, fmOpenRead);
    except
      on E: Exception do
      begin
        WriteLn('c900p: cannot open --rom ''', RomPath, ''': ', E.Message);
        Halt(2);
      end;
    end;
    try
      N := Fs.Size;
      SetLength(Img, N);
      if N > 0 then
        Fs.ReadBuffer(Img[0], N);
    finally
      Fs.Free;
    end;
    if Length(Img) <> ROM_WINDOW then
    begin
      WriteLn('error: --rom must be the interleaved $',
        IntToHex(ROM_WINDOW, 4),
        '-byte boot image (boot-H even / boot-L odd), got ', Length(Img),
        ' bytes');
      Halt(2);
    end;
    B.Reset(Img, RamKb);
  end;
  if DoInteractive then
    RunInteractive
  else
  begin
    RunSteps(Steps);
    if DoConsole and (B.SccConsole <> nil) then
      Write(TSccConsole(B.SccConsole).Text);
    if DoScreen and (B.Video <> nil) then
    begin
      WriteLn('--- video screen ---');
      if B.Video is THiResConsole then
      begin
        if THiResConsole(B.Video).LoadKernelFont(C.Mem, $A3AE6) <> $FFFFFFFF then
          Write(THiResConsole(B.Video).KernelTextJoined)
        else
          Write(THiResConsole(B.Video).TextJoined);
      end
      else if B.Video is TLoresConsole then
        Write(TLoresConsole(B.Video).TextJoined);
      WriteLn('--- end screen ---');
    end;
    WriteLn('final PC $', IntToHex(C.Pc, 6));
  end;
  C.Free;
end.

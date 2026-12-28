{$mode objfpc}{$H+}{$B+}
program c900p;

{ Command-line entry point (ports c900/cli.py). Boots a machine config
  and runs a fixed number of board steps, then optionally prints the SCC
  console transcript and the final PC.

  Batch (Python cli.py parity):
    c900p [--config server|hires|lores] [--rom INTERLEAVED_32K]
          [--rom-lo PATH --rom-hi PATH] [--hd PATH] [--fd PATH]
          [--ram-kb N] [--steps N] [--console] [--trace] [--cpu-clock MHZ] [--turbo N]

  Interactive (the fast local run): live keyboard -> C900 scan codes ->
  CIO1 (C900P.Keyboard: capitals and shifted symbols as Shift make/break,
  Backspace/DEL as the Delete key $0E, Ctrl-letter via Ctrl), console
  transcript streamed as it is produced.  Ctrl-] quits; Ctrl-D goes to
  the guest (it is how a Coherent 0.7.3 user logs out).
    c900p --interactive [--config ...] [--rom ...] [--hd ...] [--fd ...]
          [--ram-kb N] [--chunk N] [--cpu-clock MHZ] [--turbo N]

  Hard disk persistence and restore (both modes):
    --persist   keep hard-disk writes between runs.  They go to a working
                copy, HD.work beside the --hd image, which is loaded in
                place of the image when it exists and saved on exit.  The
                --hd image itself is never written: it is the restore copy.
    --restore   throw away HD.work first, so the disk starts clean.
    F2 twice (terminal or SDL window, interactive mode): restore the hard
                disk to the --hd image (dropping HD.work) and reboot.

  Defaults when the files exist: --hd assets/Coherent.0.7.3.Vol1.Hi.Res.bin,
  --rom-lo/--rom-hi assets/roms/EPROM_C_900_boot-{L,H}_V_1.0.bin.
  The ROM pair is interleaved into the 32 KB read-only window (even bytes
  from boot-H, odd from boot-L; see C900P.Loader). }

uses
  SysUtils, Classes, Math, Crt, BaseUnix, Unix,
  C900P.Cpu.K in 'C900P.Cpu.K.pas',
  C900P.Cpu in 'C900P.Cpu.pas',
  C900P.Bus in 'C900P.Bus.pas',
  C900P.Board in 'C900P.Board.pas',
  C900P.Machine in 'C900P.Machine.pas',
  C900P.Cio in 'C900P.Cio.pas',
  C900P.Keyboard in 'C900P.Keyboard.pas',
  C900P.Scc in 'C900P.Scc.pas',
  C900P.Hdc in 'C900P.Hdc.pas',
  C900P.Video.Hires in 'C900P.Video.Hires.pas',
  C900P.Video.Lores in 'C900P.Video.Lores.pas',
  C900P.Mouse in 'C900P.Mouse.pas'
  {$IFDEF HAS_SDL}
  , C900P.Sdl in 'C900P.Sdl.pas'
  , C900P.LoresFont in 'C900P.LoresFont.pas'
  {$ENDIF}
  ;

const
  DefaultHd    = 'assets/Coherent.0.7.3.Vol1.Hi.Res.bin';
  DefaultRomLo = 'assets/roms/EPROM_C_900_boot-L_V_1.0.bin';
  DefaultRomHi = 'assets/roms/EPROM_C_900_boot-H_V_1.0.bin';

var
  Config, RomPath, RomLo, RomHi, Hd, Fd: string;
  RamKb: Integer;
  Steps, Chunk, Speed: LongWord;
  CpuClockMhz: Double;
  Turbo: Integer;
  { --app: the speed limit, Turbo x a real C900 (0 = no limit); the F10
    menu's T key steps through 1, 2, 4, 8, 16 and no limit }
  AppTurbo: Integer;
  GameKeys: Boolean;   { --game-keys: held keys repeat steadily at once }
  DoConsole, DoTrace, DoInteractive, DoScreen: Boolean;
  Persist, DoRestore, RestartReq: Boolean;
  { --app: window-only run for the macOS app bundle (no terminal: the
    SDL window is the whole user interface; see tools/macapp/) }
  AppMode: Boolean;
  { --autotype: a command line typed (plus Return) once the booted
    system sits at its shell prompt; the Mac app starts games with it }
  AutoType: string;
  { the in-window menu (SDL builds): reboot keeping the hard disk's
    changes (and maybe onto another image), the diagnostics overlay, and
    the serial mouse fed from the host mouse on hires }
  RebootKeep: Boolean;
  NewHd: string;
  DiagOn: Boolean;
  ShownWelcome: Boolean;   { --app: the start-up hint has been shown }
  InvertOn: Boolean;   { --invert / menu I: hi-res window white on black }
  Arrows: string;      { --arrows: 4 keys typed for up/down/left/right }
  Mouse: TSerialMouse;
  InputMode: string;
  Swaps: array of string;
  SwapIdx: Integer;
  TermCols, TermRows: Integer;
  C: TCore;
  B: TBoard;
  I: LongWord;
  Feeder: TKeyFeeder;
  { Host bytes for the serial line (--input scc).  The SCC model holds one
    received byte (RxAvail), so bytes are released one at a time once the
    kernel has read the previous one; sending a burst would overrun it. }
  SccIn: TSccConsole;
  SccQueue: string;
  SccPos: Integer;

procedure Usage;
begin
  WriteLn('usage: c900p [--config server|hires|lores] [--rom PATH]');
  WriteLn('           [--rom-lo PATH --rom-hi PATH] [--hd PATH] [--fd PATH]');
  WriteLn('           [--ram-kb N] [--steps N] [--console] [--trace]');
  WriteLn('           [--cpu-clock MHZ] [--screen]');
  WriteLn('  --cpu-clock MHZ  the Z8001 clock (default 10; 6 = the shipped C900):');
  WriteLn('                 MHZ/6 the instructions per Coherent clock tick');
  WriteLn('  --screen     batch mode: print the decoded video screen at the end');
  WriteLn('       c900p --interactive [same machine opts] [--chunk N]');
  WriteLn('           [--input auto|scc|kbd] [--swap PATH]...');
  WriteLn('  --swap         extra floppy images; Ctrl-F in interactive mode');
  WriteLn('                 cycles the floppy medium through them');
  WriteLn('  --interactive  live input (Ctrl-] quits), console streams');
  WriteLn('  --input        auto = scc on server config, kbd on lores/hires');
  WriteLn('  --persist      keep hard-disk writes in HD.work (beside --hd) between');
  WriteLn('                 runs; the --hd image is never written');
  WriteLn('  --restore      delete HD.work first: start from the clean --hd image');
  WriteLn('  F2 twice       (interactive) restore the hard disk and reboot');
  WriteLn('  F10 / Cmd-E    (window) the emulator menu; Cmd-F or F11 full screen');
  WriteLn('  --autotype CMD (interactive) type CMD and Return once the booted');
  WriteLn('                 system shows its shell prompt');
  WriteLn('  --app          window-only interactive run (no terminal; the macOS');
  WriteLn('                 app uses it); needs USE_SDL=1 and hires or lores');
  WriteLn('  --invert       (window) show the hi-res screen white on black');
  WriteLn('  --arrows UDLR  (window) the 4 keys the arrow keys type, e.g. wsad');
  WriteLn('                 (default: the VT100 sequences ESC [ A..D)');
  WriteLn('  --speed N      hold the machine to N steps per wall-clock second');
  WriteLn('                 (about 1500000 is real time on hires); default flat out');
  WriteLn('  --app runs at a real C900''s speed (--turbo N: N times it, the clock');
  WriteLn('                 tick scaled to match); --flat-out: no limit');
  WriteLn('  --game-keys    (window) a held key repeats at once, 20 a second');
  WriteLn('  --turbo N      give the CPU N times the instructions per clock tick');
  WriteLn('                 (1-16, default 1 = a real C900); with --speed, use');
  WriteLn('                 N x 1500000 to stay in real time');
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

{ Repaint the video screen like a monitor, using raw ANSI escapes (crt's
  own window vars are unreliable on some platforms - avoid ClrScr/GotoXY).
  Lines are right-trimmed and clipped to TermCols; ESC[K clears each row. }
procedure PaintScreen(const T: string; CurRow, CurCol: Integer);
var
  Lines: TStringList;
  R, First, Last: Integer;
  Line: string;
  MaxX, MaxY: Integer;
begin
  MaxX := TermCols;
  if MaxX < 1 then
    MaxX := 80;
  MaxY := TermRows;
  if MaxY < 1 then
    MaxY := 24;
  Lines := TStringList.Create;
  try
    Lines.Text := T;
    { TrimRight, not a while-loop on Line[Length(Line)]: B+ evaluates
      both operands, so that loop reads Line[0] of an empty row and
      crashes }
    for R := 0 to Lines.Count - 1 do
      Lines[R] := TrimRight(Lines[R]);
    { the guest screen can be taller than the terminal (hires kernel
      console 32 rows, lores 25): keep the last non-blank row - where the
      prompt is - on screen }
    Last := -1;
    for R := 0 to Lines.Count - 1 do
      if Lines[R] <> '' then
        Last := R;
    First := 0;
    if Last + 1 > MaxY then
      First := Last + 1 - MaxY;
    for R := 0 to MaxY - 1 do
    begin
      Line := '';
      if First + R < Lines.Count then
        Line := Lines[First + R];
      if Length(Line) > MaxX then
        SetLength(Line, MaxX);
      Write(#27'[', IntToStr(R + 1), ';1H', Line, #27'[K');
    end;
    { park the terminal cursor on the guest's cursor cell, when known }
    if (CurRow >= First) and (CurRow - First < MaxY) and (CurCol >= 0) then
      if CurCol < MaxX then
        Write(#27'[', IntToStr(CurRow - First + 1), ';',
          IntToStr(CurCol + 1), 'H');
    Flush(Output);
  finally
    Lines.Free;
  end;
end;

{ Write straight to fd 1, past Crt: Crt's output driver parses escape
  sequences itself and drops private modes such as ?1049h. }
procedure RawOut(const S: string);
begin
  Flush(Output);
  if S <> '' then
    fpWrite(StdOutputHandle, S[1], Length(S));
end;

{ The video console runs on the terminal's alternate screen (as vi and
  less do): nothing it paints lands in the scrollback, and quitting
  brings back the shell screen as it was. }
procedure EnterVideoScreen;
begin
  RawOut(#27'[?1049h'#27'[H'#27'[2J');
end;

{ Leave the alternate screen, then print the last guest screen (blank
  rows at the top and bottom dropped) so the session's end is kept. }
procedure LeaveVideoScreen(const T: string);
var
  Lines: TStringList;
  R, First, Last: Integer;
  Outs: string;
begin
  RawOut(#27'[?1049l');
  Lines := TStringList.Create;
  try
    Lines.Text := T;
    First := -1;
    Last := -1;
    for R := 0 to Lines.Count - 1 do
    begin
      Lines[R] := TrimRight(Lines[R]);
      if Lines[R] <> '' then
      begin
        if First < 0 then
          First := R;
        Last := R;
      end;
    end;
    Outs := '';
    if First >= 0 then
      for R := First to Last do
        Outs := Outs + Lines[R] + #13#10;
    RawOut(Outs);
  finally
    Lines.Free;
  end;
end;

{ Run N board steps; with --trace, report a PC parked for 1M steps
  (CLI-side loop detection; the Python cpu.trace equivalent). }
procedure RunSteps(N: LongWord);
var
  J: LongWord;
  LastPc: LongWord;
  SamePc: LongWord;
  Quiet: Boolean;
begin
  LastPc := 0;
  SamePc := 0;
  { Fast path: nothing to feed (no key, mouse byte or serial byte
    waiting) and no trace, so the per-step checks can be skipped.  Each
    test on its own line: $B+ evaluates every operand of 'and'. }
  Quiet := not DoTrace;
  if Feeder <> nil then
    if Feeder.Busy then
      Quiet := False;
  if Mouse <> nil then
    if Mouse.Pending > 0 then
      Quiet := False;
  if SccIn <> nil then
    if SccPos <= Length(SccQueue) then
      Quiet := False;
  if Quiet then
  begin
    for J := 1 to N do
      B.Step;
    Exit;
  end;
  for J := 1 to N do
  begin
    if Feeder <> nil then
      Feeder.Service;
    if Mouse <> nil then
      Mouse.Pump(1);
    { nested ifs, not 'and': B+ would dereference a nil SccIn }
    if SccIn <> nil then
      if SccPos <= Length(SccQueue) then
        if not SccIn.Ch[CH_B].RxAvail then
        begin
          SccIn.SendB(Ord(SccQueue[SccPos]));
          Inc(SccPos);
          if SccPos > Length(SccQueue) then
          begin
            SccQueue := '';
            SccPos := 1;
          end;
        end;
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

{ Interactive mode: poll the host keyboard, map each character to key
  events (C900P.Keyboard), pace them into the CIO1 keyboard channel,
  stream new console output.  Ctrl-] (HOST_QUIT_KEY, byte $1D) quits;
  Ctrl-D is typed into the guest. }
{$IFDEF HAS_SDL}
const
  LR_COLS = 80;
  LR_ROWS = 25;
  LR_PITCH = LR_COLS;                       { bytes per scanline }
  LR_W = LR_COLS * LORES_FONT_W;            { 640 }
  LR_H = LR_ROWS * LORES_FONT_H;            { 400 }

var
  LoresFb: array[0..LR_PITCH * LR_H - 1] of Byte;

{ Text only: rasterise the lo-res screen into LoresFb (1 bpp, 1 = lit)
  with the clean-room Spleen glyphs (C900P.LoresFont).  Cell order and
  attributes as the suites decode them (TLoresConsole.CellOrder,
  AttrFlagsOf): Reverse inverts the cell, Underline lights scanline 13;
  Flash and HalfBright are not shown.  The CRTC cursor (R14/R15) is a
  solid block.  Codes outside $20-$7E draw as blanks. }
procedure RasteriseLores(L: TLoresConsole);
var
  Cols, Rows, Start, Idx, Cur: LongWord;
  R, Cc, Y: Integer;
  Ch, Attr, G: Byte;
  Coherent: Boolean;
  Ev0, Od1: LongWord;
  F: TAttrFlags;
begin
  FillChar(LoresFb, SizeOf(LoresFb), 0);
  L.ScreenGeometry(Cols, Rows, Start);
  if (Cols = 0) or (Rows = 0) then
    Exit;
  { Which byte of a cell is the character: count non-blank printable
    bytes ($21-$7E) in each half.  CellOrder counts spaces too, and the
    ROM's blank fill puts $20 in the attribute byte, so during the boot
    diagnostics it picked the wrong half and drew attributes as text. }
  Ev0 := 0;
  Od1 := 0;
  for R := 0 to Integer(Rows * Cols) - 1 do
  begin
    Idx := ((Start + LongWord(R)) * 2) and (LORES_VRAM_SIZE - 1);
    if (L.Vram^[Idx] > $20) and (L.Vram^[Idx] < $7F) then
      Inc(Ev0);
    if (L.Vram^[Idx + 1] > $20) and (L.Vram^[Idx + 1] < $7F) then
      Inc(Od1);
  end;
  Coherent := Od1 > Ev0;
  Cur := L.Crtc.CursorAddress;
  for R := 0 to Integer(Rows) - 1 do
  begin
    if R >= LR_ROWS then
      Break;
    for Cc := 0 to Integer(Cols) - 1 do
    begin
      if Cc >= LR_COLS then
        Break;
      Idx := ((Start + LongWord(R) * Cols + LongWord(Cc)) * 2) and
        (LORES_VRAM_SIZE - 1);
      if Coherent then
      begin
        Ch := L.Vram^[Idx + 1];
        Attr := L.Vram^[Idx];
      end
      else
      begin
        Ch := L.Vram^[Idx];
        Attr := L.Vram^[Idx + 1];
      end;
      F := L.AttrFlagsOf(Attr);
      for Y := 0 to LORES_FONT_H - 1 do
      begin
        G := 0;
        if (Ch >= $20) and (Ch <= $7E) then
          G := LoresFont[Ch, Y];
        if F.Underline then
          if Y = 13 then
            G := $FF;
        if F.Reverse then
          G := not G;
        if Start + LongWord(R) * Cols + LongWord(Cc) = Cur then
          G := not G;
        LoresFb[(R * LORES_FONT_H + Y) * LR_PITCH + Cc] := G;
      end;
    end;
  end;
end;
{$ENDIF}

{ ------------------------------------------- hard disk work copy }

function WorkPath: string;
begin
  Result := Hd + '.work';
end;

{$IFDEF HAS_SDL}
var
  SdlWin: TSdlWindow;
{$ENDIF}

procedure Note(const Msg: string);
begin
  {$IFDEF HAS_SDL}
  { --app has no terminal: show the note in the window's title bar }
  if AppMode and (SdlWin <> nil) then
  begin
    SdlWin.ShowNote(Msg);
    Exit;
  end;
  {$ENDIF}
  if DoInteractive and (B <> nil) and (B.Video <> nil) then
    Write(#27'[', IntToStr(TermRows), ';1H', 'c900p: ', Msg, #27'[K')
  else
  begin
    WriteLn;
    WriteLn('c900p: ', Msg);
  end;
  Flush(Output);
end;

{ --persist: save the hard disk to HD.work if the guest wrote to it. }
procedure SaveHardDisk;
var
  Hdc: THardDiskController;
begin
  if not Persist or (Hd = '') or (B = nil) or (B.Hdc = nil) then
    Exit;
  Hdc := THardDiskController(B.Hdc);
  if not Hdc.Hd.Present or not Hdc.Hd.Dirty then
    Exit;
  try
    Hdc.Hd.SaveContents(WorkPath);
    WriteLn('c900p: hard disk saved to ', WorkPath);
  except
    on E: Exception do
      WriteLn('c900p: could not save hard disk to ', WorkPath, ': ',
        E.Message);
  end;
end;

{ Build the machine; with --persist, swap in HD.work when it exists. }
procedure BootMachine;
var
  Img: array of Byte;
  Fs: TFileStream;
  N: Int64;
  Hdc: THardDiskController;
begin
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
  if Persist and (Hd <> '') and FileExists(WorkPath) then
  begin
    Hdc := THardDiskController(B.Hdc);
    if Hdc.Hd.LoadContents(WorkPath) then
      WriteLn('c900p: hard disk from ', WorkPath,
        ' (--restore or F2 twice goes back to ', Hd, ')')
    else
      WriteLn('c900p: ignoring ', WorkPath,
        ': not the same size as ', Hd);
  end;
end;

{ Drop HD.work and the old machine's disk bytes; the caller reboots. }
procedure DiscardHardDisk;
var
  Hdc: THardDiskController;
begin
  if (Hd <> '') and FileExists(WorkPath) then
    DeleteFile(WorkPath);
  if (B <> nil) and (B.Hdc <> nil) then
  begin
    Hdc := THardDiskController(B.Hdc);
    SetLength(Hdc.Hd.Image, 0);
  end;
end;

{ A host file dialog for the in-window menu: the macOS chooser via
  osascript, zenity elsewhere.  '' when cancelled or unavailable.  The
  emulator waits while it is open. }
function ChooseFile(const Prompt, StartDir: string): string;
var
  Tmp, Cmd, Dir: string;
  L: TStringList;
begin
  Result := '';
  Tmp := GetTempDir + 'c900p-choose-' + IntToStr(fpGetPid) + '.txt';
  Dir := StringReplace(StartDir, '"', '', [rfReplaceAll]);
  Dir := StringReplace(Dir, '''', '', [rfReplaceAll]);
  {$IFDEF DARWIN}
  Cmd := 'osascript -e ''tell me to activate'' -e ''POSIX path of (choose file with prompt "' +
    Prompt + '"';
  if (Dir <> '') and DirectoryExists(Dir) then
    Cmd := Cmd + ' default location (POSIX file "' + Dir + '")';
  Cmd := Cmd + ')'' > "' + Tmp + '" 2>/dev/null';
  {$ELSE}
  Cmd := 'zenity --file-selection --title="' + Prompt + '"';
  if (Dir <> '') and DirectoryExists(Dir) then
    Cmd := Cmd + ' --filename="' + IncludeTrailingPathDelimiter(Dir) + '"';
  Cmd := Cmd + ' > "' + Tmp + '" 2>/dev/null';
  {$ENDIF}
  fpSystem(Cmd);
  if FileExists(Tmp) then
  begin
    L := TStringList.Create;
    try
      L.LoadFromFile(Tmp);
      if L.Count > 0 then
        Result := Trim(L[0]);
    finally
      L.Free;
    end;
    DeleteFile(Tmp);
  end;
  if (Result <> '') and not FileExists(Result) then
    Result := '';
end;

function FmtRate(R: Double): string;
begin
  if R >= 1e6 then
    Result := FormatFloat('0.0', R / 1e6) + 'M'
  else
    Result := FormatFloat('0', R / 1e3) + 'k';
end;

procedure RunInteractive;
const
  { display refresh: 60 per second, as a Mac screen refreshes (a 50 Hz
    refresh on a 60 Hz screen repeats every fifth frame: visible judder);
    the steps 16, 17, 17 ms make 60 a second from millisecond ticks }
  FRAME_STEPS_MS: array[0..2] of Integer = (16, 17, 17);
  POLL_MS = 4;     { window events (keys, mouse) at most this often }
  MENU_MAIN = 0;              { the in-window menu's pages }
  MENU_HELP = 1;
  MENU_CONFIRM_RESTORE = 2;
  APP_CHUNK = 50000;   { --app: steps between checks (~2 ms) }
  { A real C900 runs Coherent's 100 Hz clock tick every 15,000 steps
    (CT3 time constant 30000), so 1.5M steps are one second of its
    time: holding the machine there makes guest seconds real seconds }
  REAL_STEPS_PER_SEC = 1500000;
  KEY_REPEAT_DELAY_MS = 150;   { --game-keys: first repeat }
  KEY_REPEAT_MS = 50;          { then 20 a second }
var
  SpeedT0, SpeedSteps, SpeedDue: QWord;
  Kbd: TZ8036CIO;
  Scc: TSccConsole;
  Hdc: THardDiskController;
  Vid: TObject;
  FontBase: LongWord;
  Mode: string;
  Ch: Char;
  Ev: TKeyEvents;
  CurRow, CurCol: Integer;
  NextFontScan: QWord;
  LCols, LAddr, LStart: LongWord;
  J: LongWord;
  T: string;
  LastLen: LongInt;
  Quit: Boolean;
  RestoreArmedUntil: QWord;
  AutoTyped: Boolean;
  AppLimitArmed, Booting: Boolean;
  BootUntil: QWord;
  AutoIdle: Integer;
  MenuOpen: Boolean;
  MenuPage: Integer;   { MENU_MAIN, MENU_HELP, MENU_CONFIRM_RESTORE }
  DiagT0, DiagSteps, DiagFrames, BootTick, TotalSteps: QWord;
  DiagRate, DiagFps: Double;
  DiagText, MenuText, Pick: string;
  {$IFDEF HAS_SDL}
  LastMouseButtons, Mb: Integer;
  GuestX, GuestY, Mdx, Mdy: Integer;
  LastDelivered, LastDeliverTick: QWord;
  GuestMouse: Boolean;
  {$ENDIF}
  NextFrame, NextPoll, NextRepeat: QWord;
  FrameIdx: Integer;
  DiagDrawn: QWord;
  DiagDrawnRate: Double;
  Prompt: string;
  PrevT: string;
  {$IFDEF HAS_SDL}
  SdlKeys: string;
  SdlSwaps, K: Integer;
  SdlQuit: Boolean;
  {$ENDIF}

  { Ctrl-F (terminal) or F1 (SDL window): next --swap image into the
    floppy drive. }
  procedure SwapFloppy;
  begin
    if (Hdc = nil) or (Length(Swaps) = 0) then
      Exit;
    Hdc.Floppy.Load(Swaps[SwapIdx]);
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

  { F2: the first press arms, a second within 3 s restores the hard disk
    to the --hd image and reboots (the loop ends with RestartReq set). }
  procedure RestoreKey;
  begin
    if Hd = '' then
    begin
      Note('no hard disk to restore');
      Exit;
    end;
    if GetTickCount64 <= RestoreArmedUntil then
    begin
      RestartReq := True;
      Quit := True;
    end
    else
    begin
      RestoreArmedUntil := GetTickCount64 + 3000;
      Note('press F2 again to restore the hard disk to ' + Hd +
        ' and reboot (all changes are lost)');
    end;
  end;

  { One host character to the guest: serial byte or key events. }
  procedure InjectChar(KCh: Char);
  begin
    if Mode = 'scc' then
      SccQueue := SccQueue + KCh   { paced by RunSteps }
    else if KeyEvents(KCh, Ev) then
      Feeder.Add(Ev);
  end;

  { --app speed limit: N times a real C900, the clock tick scaled with
    it (CioTickScale) so a guest second stays a real second; 0 = flat
    out, as fast as the host goes (the guest clock then runs fast) }
  procedure ApplyAppSpeed(N: Integer);
  begin
    AppTurbo := N;
    Booting := False;
    if N > 0 then
    begin
      CioTickScale := N;
      { the clock (10 MHz by default, 6 MHz for the shipped machine)
        times the turbo factor }
      Speed := QWord(REAL_STEPS_PER_SEC) * LongWord(N) * CioClockPermille
        div 1000;
      Chunk := Speed div 200;   { 5 ms of machine time between checks }
    end
    else
    begin
      CioTickScale := 1;
      Speed := 0;
      Chunk := APP_CHUNK;
    end;
    SpeedT0 := GetTickCount64;
    SpeedSteps := 0;
  end;

  { the boot (ROM, kernel, rc) runs flat out: at a real C900's speed it
    takes the best part of a minute }
  procedure ApplyBootSpeed;
  begin
    Booting := True;
    BootUntil := GetTickCount64 + 60000;
    CioTickScale := 1;
    Speed := 0;
    Chunk := APP_CHUNK;
  end;

  function ClockName: string;
  begin
    if CioClockPermille = 1000 then
      Result := '6 MHz (the shipped C900)'
    else
      Result := FormatFloat('0.#', CpuClockMhz) + ' MHz';
  end;

  function SpeedName(N: Integer): string;
  begin
    if N = 0 then
      Result := 'no limit (game clocks run fast)'
    else if N = 1 then
      Result := 'normal (no turbo)'
    else
      Result := IntToStr(N) + 'x turbo';
  end;

  { menu C: the Z8001's clock, 10 MHz (the default: the announced
    machine's rate) or the shipped C900's 6 MHz }
  procedure SetClock(Mhz: Double);
  begin
    CpuClockMhz := Mhz;
    CioClockPermille := Round(Mhz * 1000 / 6);
    B.CpuClockHz := Round(Mhz * 1000000);
    if not Booting then
      ApplyAppSpeed(AppTurbo);
  end;

  { a file name cut to fit the menu }
  function Short(const S: string): string;
  begin
    if Length(S) > 26 then
      Result := Copy(S, 1, 23) + '...'
    else
      Result := S;
  end;

  { The in-window menu (F10 or Cmd-E): one key, or a click, per entry.
    The machine is paused while it is open.  Settings (T, C, W, I, D) keep
    it open so their new value shows; the rest act and close it. }
  function MenuLines: string;
  const
    OnOff: array[Boolean] of string = ('off', 'on');
  var
    FdName, HdName: string;
  begin
    if MenuPage = MENU_HELP then
    begin
      Result := 'Keys in the Commodore 900 window' + #10 +
        '' + #10 +
        '  F10 or Cmd-E      this menu (the machine pauses)' + #10 +
        '  Cmd-F or F11      full screen on/off' + #10 +
        '                    (Alt-Return or Cmd-Return too)' + #10 +
        '  F1                next floppy of the set' + #10 +
        '  F2, F2            restore the hard disk, reboot' + #10 +
        '  Arrow keys        cursor keys (W A S D in some games)' + #10 +
        '  Ctrl-]            quit (closing the window does too)' + #10 +
        '' + #10 +
        'The window can be resized; the screen keeps its shape.' + #10 +
        'Your hard-disk changes are kept when you quit.' + #10 +
        '' + #10 +
        'At the Coherent prompt' + #10 +
        '  login: root       log in (lo-res machines)' + #10 +
        '  ls /usr/games     list the games on a games disk' + #10 +
        '  Ctrl-C            stop a running program' + #10 +
        '' + #10 +
        ' Esc Back to the menu';
      Exit;
    end;
    if MenuPage = MENU_CONFIRM_RESTORE then
    begin
      Result := 'Restore the hard disk?' + #10 +
        '' + #10 +
        'This puts back the clean copy of ' + ExtractFileName(Hd) + #10 +
        'and reboots.  Everything saved on the hard disk since' + #10 +
        'it was first started is lost.' + #10 +
        '' + #10 +
        ' Y   Yes, restore it and reboot' + #10 +
        ' N   No, keep my changes' + #10 +
        '' + #10 +
        ' Esc Back to the menu';
      Exit;
    end;
    if Hdc.Floppy.Present then
      FdName := ExtractFileName(Hdc.Floppy.ImagePath)
    else
      FdName := 'empty';
    if Hd = '' then
      HdName := 'none'
    else
      HdName := ExtractFileName(Hd);
    Result := 'Commodore 900  -  paused' + #10 +
      '' + #10 +
      'Settings' + #10 +
      ' C   CPU clock: ' + ClockName + #10 +
      ' T   Speed: ' + SpeedName(AppTurbo) + #10 +
      {$IFDEF HAS_SDL}
      ' W   Full screen (now ' + OnOff[SdlWin.FullScreen] + ')' + #10 +
      {$ENDIF}
      ' I   White text on black (now ' + OnOff[InvertOn] + ')' + #10 +
      ' D   Diagnostics (now ' + OnOff[DiagOn] + ')' + #10 +
      '' + #10 +
      'Disks' + #10 +
      ' F   Change floppy...      (now: ' + Short(FdName) + ')' + #10 +
      ' E   Eject floppy' + #10 +
      ' H   Change hard disk...   (now: ' + Short(HdName) + '; reboots)' + #10 +
      '' + #10 +
      'Machine' + #10 +
      ' B   Reboot (keeps hard-disk changes)' + #10 +
      ' R   Restore hard disk to its clean copy...' + #10 +
      ' K   Keys and help' + #10 +
      ' Q   Quit (hard-disk changes are kept)' + #10 +
      '' + #10 +
      ' Esc Back to the machine      (click an entry, or press its key)';
  end;

  { one menu key; True keeps the menu open }
  function MenuKey(KCh: Char): Boolean;
  var
    P: string;
  begin
    Result := False;
    if MenuPage <> MENU_MAIN then
    begin
      if (MenuPage = MENU_CONFIRM_RESTORE) and (UpCase(KCh) = 'Y') then
      begin
        RebootKeep := False;
        RestartReq := True;
        Quit := True;
        Note('restoring ' + ExtractFileName(Hd) + ' and rebooting');
      end
      else
        Result := True;   { No / Esc / anything else: back to the menu }
      MenuPage := MENU_MAIN;
      Exit;
    end;
    case UpCase(KCh) of
      'D':
        begin
          DiagOn := not DiagOn;
          Result := True;
        end;
      'I':
        begin
          InvertOn := not InvertOn;
          {$IFDEF HAS_SDL}
          SdlWin.Invert := InvertOn and (Vid is THiResConsole);
          {$ENDIF}
          Result := True;
        end;
      {$IFDEF HAS_SDL}
      'W':
        begin
          SdlWin.FullScreen := not SdlWin.FullScreen;
          Result := True;
        end;
      {$ENDIF}
      'K', '?':
        begin
          MenuPage := MENU_HELP;
          Result := True;
        end;
      'C':
        begin
          if CioClockPermille = 1000 then
            SetClock(10.0)
          else
            SetClock(6.0);
          Note('CPU clock: ' + ClockName);
          Result := True;
        end;
      'T':
        if not AppMode then
          Note('the speed setting is for the app window')
        else
        begin
          case AppTurbo of
            0: ApplyAppSpeed(1);
            1: ApplyAppSpeed(2);
            2, 3: ApplyAppSpeed(4);
            4..7: ApplyAppSpeed(8);
            8..15: ApplyAppSpeed(16);
          else
            ApplyAppSpeed(0);
          end;
          Note('speed: ' + SpeedName(AppTurbo));
          Result := True;
        end;
      'F':
        begin
          P := ChooseFile('Choose a floppy image for the Commodore 900',
            ExtractFileDir(Hdc.Floppy.ImagePath));
          if P <> '' then
          begin
            Hdc.Floppy.Load(P);
            Fd := P;
            Note('floppy <- ' + ExtractFileName(P));
          end;
        end;
      'E':
        begin
          Hdc.Floppy.Load('');
          Fd := '';
          Note('floppy ejected');
        end;
      'H':
        begin
          P := ChooseFile('Choose a hard-disk image (the machine reboots onto it)',
            ExtractFileDir(Hd));
          if LowerCase(ExtractFileExt(P)) = '.gz' then
            Note('unpack ' + ExtractFileName(P) + ' first (it is gzipped)')
          else if P <> '' then
          begin
            NewHd := P;
            RebootKeep := True;
            RestartReq := True;
            Quit := True;
          end;
        end;
      'B':
        begin
          RebootKeep := True;
          RestartReq := True;
          Quit := True;
        end;
      'R':
        if Hd = '' then
          Note('there is no hard disk to restore')
        else
        begin
          MenuPage := MENU_CONFIRM_RESTORE;
          Result := True;
        end;
      'Q':
        Quit := True;
    else
      Exit;   { Esc and other keys only close the menu }
    end;
  end;

  function LimitText: string;
  begin
    if AppMode and Booting then
      Result := 'none while booting, then ' + SpeedName(AppTurbo)
    else if AppMode then
      Result := SpeedName(AppTurbo) + '  (menu T)'
    else if Speed > 0 then
      Result := FmtRate(Speed) + ' steps/s'
    else
      Result := 'none';
  end;

  function DiagLines: string;
  const
    XlateMode: array[Boolean] of string = ('strict translation',
      'fast (memoised) translation');
  var
    Up: QWord;
    St, HdState, FdName: string;
  begin
    Up := (GetTickCount64 - BootTick) div 1000;
    if C.Pc = $300FC2 then
      St := 'idle (kernel wait loop)'
    else
      St := 'running';
    if Hd = '' then
      HdState := 'none'
    else
    begin
      HdState := ExtractFileName(Hd);
      if Hdc.Hd.Dirty then
        HdState := HdState + ', changed'
      else
        HdState := HdState + ', unchanged';
      if Persist then
        HdState := HdState + ' (kept)';
    end;
    if Hdc.Floppy.Present then
      FdName := ExtractFileName(Hdc.Floppy.ImagePath)
    else
      FdName := 'none';
    Result := 'Diagnostics   (F10 or Cmd-E: menu)' + #10 +
      'Speed     ' + FmtRate(DiagRate) + ' steps/s, ' +
        FormatFloat('0.0', DiagRate / REAL_STEPS_PER_SEC) + 'x a 6 MHz C900' + #10 +
      'Clock     Z8001 at ' + ClockName + #10 +
      'Limit     ' + LimitText + #10 +
      'Display   ' + FormatFloat('0', DiagFps) + ' refreshes/s, ' +
        FormatFloat('0', DiagDrawnRate) + ' with a changed screen' + #10 +
      'CPU       PC $' + IntToHex(C.Pc, 6) + ', ' + St + #10 +
      'MMU       ' + XlateMode[C.MemoXlate] + #10 +
      'Run       ' + Config + ', ' + IntToStr(RamKb) + ' KB, up ' +
        Format('%d:%.2d:%.2d', [Up div 3600, (Up div 60) mod 60, Up mod 60]) +
        ', ' + FmtRate(TotalSteps) + ' steps' + #10 +
      'Hard disk ' + HdState + #10 +
      'Floppy    ' + FdName;
    {$IFDEF HAS_SDL}
    if Mouse <> nil then
    begin
      if (SdlWin <> nil) and SdlWin.MouseSeen then
        Result := Result + #10 + 'Mouse     serial port 2, ' +
          IntToStr(Mouse.Pending) + ' bytes queued, ' +
          IntToStr(Mouse.Delivered) + ' read'
      else
        Result := Result + #10 + 'Mouse     serial port 2, not moved yet';
    end;
    {$ENDIF}
  end;

  {$IFDEF HAS_SDL}
  { Host mouse -> serial mouse packets.  The guest pointer follows the
    host pointer absolutely: each report carries the distance from where
    the guest pointer should be now (GuestX/Y, clamped to the screen as
    GEM clamps it) to the host pointer, so lost or late packets cannot
    leave the two apart, and pushing to a screen edge always re-aligns
    them.  Motion is only sent once the previous report has gone (no
    backlog, so no lag); a button change is never dropped. }
  procedure FeedMouse;
  var
    Moved, BtnChanged: Boolean;
  begin
    if Mouse.Delivered <> LastDelivered then
    begin
      LastDelivered := Mouse.Delivered;
      LastDeliverTick := GetTickCount64;
      if Mouse.Delivered > 20 then
        GuestMouse := True;   { a program (GEM) is reading the mouse }
    end
    else if (Mouse.Pending > 0) and
            (GetTickCount64 > LastDeliverTick + 1000) then
    begin
      { nothing has read the port for a second: drop the backlog; after
        five, nothing is using the mouse, so expect the next reader (GEM
        starting) to put its pointer mid-screen }
      Mouse.Clear;
      if GetTickCount64 > LastDeliverTick + 5000 then
      begin
        GuestX := 512;
        GuestY := 400;
        GuestMouse := False;
      end;
    end;
    SdlWin.ShowHostCursor(not GuestMouse);
    if not SdlWin.MouseSeen then
      Exit;
    Mb := 0;
    if (SdlWin.MouseButtons and 1) <> 0 then
      Mb := Mb or MOUSE_BTN_LEFT;
    if (SdlWin.MouseButtons and 2) <> 0 then
      Mb := Mb or MOUSE_BTN_MIDDLE;
    if (SdlWin.MouseButtons and 4) <> 0 then
      Mb := Mb or MOUSE_BTN_RIGHT;
    BtnChanged := SdlWin.MouseButtons <> LastMouseButtons;
    Mdx := EnsureRange(SdlWin.MouseX - GuestX, -254, 254);
    Mdy := EnsureRange(SdlWin.MouseY - GuestY, -254, 254);
    Moved := (Mdx <> 0) or (Mdy <> 0);
    if BtnChanged or (Moved and (Mouse.Pending = 0)) then
    begin
      if Mouse.Pending > 400 then
        Exit;   { nobody reading and the clear is due: do not grow }
      if Mouse.Pending = 0 then
        LastDeliverTick := GetTickCount64;   { a fresh wait starts }
      Mouse.Report(Mdx, Mdy, Mb);
      GuestX := EnsureRange(GuestX + Mdx, 0, 1023);
      GuestY := EnsureRange(GuestY + Mdy, 0, 799);
      LastMouseButtons := SdlWin.MouseButtons;
    end;
  end;
  {$ENDIF}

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
  NextFontScan := 0;
  if ((Mode = 'kbd') and (Kbd = nil)) or ((Mode = 'scc') and (Scc = nil)) then
  begin
    WriteLn('c900p: input device missing for --input ', Mode);
    Halt(2);
  end;
  if Mode = 'kbd' then
  begin
    Feeder := TKeyFeeder.Create(Kbd);
    { --app runs at a real C900's 1.5M steps a second, where the 100k
      default settle is 67 ms a key event (a shifted key is three):
      typing and held game keys crawled.  15k is 10 ms, still well past
      the kernel ISR's window. }
    if AppMode then
      Feeder.SettleSteps := 15000;
  end
  else
  begin
    SccIn := Scc;
    SccQueue := '';
    SccPos := 1;
  end;
  {$IFDEF HAS_SDL}
  { hires: the real framebuffer in a window; lores: its text screen drawn
    with a clean-room font (text only).  Window keys go to the
    same input path as the terminal's.  The terminal keeps the decoded
    text view and the Ctrl-] quit key. }
  { the window outlives a restore-and-reboot, so make it only once }
  if SdlWin <> nil then
    { keep it }
  else if (Vid <> nil) and (Vid is THiResConsole) then
    SdlWin := TSdlWindow.Create(1024, 800, 'Commodore 900 - hi-res monitor')
  else if (Vid <> nil) and (Vid is TLoresConsole) then
    SdlWin := TSdlWindow.Create(LR_W, LR_H, 'Commodore 900 - lo-res monitor',
      2);
  if SdlWin <> nil then
    SdlWin.GameKeys := GameKeys;
  { the first start (not a reboot): say where the menu and help are }
  if (SdlWin <> nil) and AppMode and not ShownWelcome then
  begin
    ShownWelcome := True;
    SdlWin.ShowNote('F10 or Cmd-E: menu, speed, disks and help' + #10 +
      'Cmd-F: full screen      close the window to quit', 9000);
  end;
  if (SdlWin <> nil) and (Length(Arrows) = 4) then
    for K := 0 to 3 do
      SdlWin.ArrowKeys[K] := Arrows[K + 1];
  {$ENDIF}
  if AppMode then
    { no terminal to paint }
  else if Vid <> nil then
    EnterVideoScreen
  else
  begin
    WriteLn('c900p: interactive mode (--input ', Mode, ') - Ctrl-] quits');
    WriteLn('c900p: log out of Coherent with Ctrl-D (exit does not end an interactive 0.7.3 shell)');
    Flush(Output);
  end;
  LastLen := 0;
  { --app also watches for the first prompt without an --autotype: the
    boot runs flat out and the speed limit starts there }
  AutoTyped := (AutoType = '') and not AppMode;
  AutoIdle := 0;
  MenuOpen := False;
  MenuPage := MENU_MAIN;
  BootTick := GetTickCount64;
  DiagT0 := BootTick;
  DiagSteps := 0;
  DiagFrames := 0;
  TotalSteps := 0;
  DiagRate := 0;
  DiagFps := 0;
  DiagText := '';
  MenuText := '';
  {$IFDEF HAS_SDL}
  LastMouseButtons := 0;
  { hires: a serial mouse on the first aux SCC (the GEM port's mouse
    port), fed from the host mouse over the window }
  if (Mouse = nil) and (Config = 'hires') and (Length(B.AuxSccs) > 0) then
    Mouse := TSerialMouse.Create(TSccConsole(B.AuxSccs[0]));
  { where the guest's pointer should be: GEM starts it mid-screen }
  GuestX := 512;
  GuestY := 400;
  LastDelivered := 0;
  LastDeliverTick := GetTickCount64;
  GuestMouse := False;
  if SdlWin <> nil then
    SdlWin.ShowHostCursor(True);
  {$ENDIF}
  PrevT := '';
  NextFrame := 0;
  NextPoll := 0;
  NextRepeat := 0;
  FrameIdx := 0;
  DiagDrawn := 0;
  DiagDrawnRate := 0;
  { --app: short chunks, so the screen is sampled and input polled on
    time; 200k-step chunks quantised the refresh to 7-20 ms steps }
  Booting := False;
  BootUntil := 0;
  AppLimitArmed := AppMode and (NextVal('--chunk') = '') and
    (NextVal('--speed') = '');
  if AppLimitArmed then
    ApplyBootSpeed;
  Quit := False;
  RestartReq := False;
  RestoreArmedUntil := 0;
  SpeedT0 := GetTickCount64;
  SpeedSteps := 0;
  while not Quit do
  begin
    { --app: stdin is not a terminal (Finder starts the app with
      /dev/null), so all input comes from the window }
    while (not AppMode) and KeyPressed do
    begin
      Ch := ReadKey;
      if IsHostQuitKey(Ch) then
        Quit := True
      else if Ch = #6 then
        SwapFloppy
      else if Ch = #0 then
      begin
        { Crt extended key: F2 (#60) is restore; the rest (arrows,
          other F-keys) are not mapped [TBD] }
        if ReadKey = #60 then
          RestoreKey;
      end
      else
        InjectChar(Ch);
    end;
    {$IFDEF HAS_SDL}
    if (SdlWin <> nil) and (GetTickCount64 >= NextPoll) then
    begin
      NextPoll := GetTickCount64 + POLL_MS;
      SdlWin.Poll(SdlKeys, SdlSwaps, SdlQuit);
      SdlWin.Invert := InvertOn and (Vid is THiResConsole);
      if SdlQuit then
        Quit := True;
      if Odd(SdlWin.MenuPresses) then
      begin
        MenuOpen := not MenuOpen;
        MenuPage := MENU_MAIN;
      end;
      if MenuOpen then
      begin
        if SdlWin.MenuClick <> #0 then
          SdlKeys := SdlKeys + SdlWin.MenuClick;
        for K := 1 to Length(SdlKeys) do
          if MenuOpen and not Quit then
            MenuOpen := MenuKey(SdlKeys[K]);
      end
      else
      begin
        for K := 1 to SdlSwaps do
          SwapFloppy;
        for K := 1 to SdlWin.RestorePresses do
          RestoreKey;
        for K := 1 to Length(SdlKeys) do
          InjectChar(SdlKeys[K]);
        { --game-keys: a held key repeats from KEY_REPEAT_DELAY_MS at a
          steady rate, and only once the last one has been taken (so
          letting go stops the move at once: no queue to drain) }
        if SdlWin.HeldText = '' then
          NextRepeat := 0
        else if GetTickCount64 >= SdlWin.HeldSince + KEY_REPEAT_DELAY_MS then
          if GetTickCount64 >= NextRepeat then
            if not Feeder.Busy then
            begin
              for K := 1 to Length(SdlWin.HeldText) do
                InjectChar(SdlWin.HeldText[K]);
              NextRepeat := GetTickCount64 + KEY_REPEAT_MS;
            end;
        if Mouse <> nil then
          FeedMouse;
      end;
    end;
    {$ENDIF}
    if Quit then
      Break;
    if Booting then
      if AutoTyped or (GetTickCount64 >= BootUntil) then
        ApplyAppSpeed(AppTurbo);
    if MenuOpen then
      Sleep(10)   { paused: the display and the menu still refresh }
    else
    begin
      RunSteps(Chunk);
      Inc(DiagSteps, Chunk);
      Inc(TotalSteps, Chunk);
    end;
    if GetTickCount64 >= DiagT0 + 1000 then
    begin
      DiagRate := DiagSteps * 1000.0 / (GetTickCount64 - DiagT0);
      DiagFps := DiagFrames * 1000.0 / (GetTickCount64 - DiagT0);
      DiagDrawnRate := DiagDrawn * 1000.0 / (GetTickCount64 - DiagT0);
      DiagDrawn := 0;
      DiagT0 := GetTickCount64;
      DiagSteps := 0;
      DiagFrames := 0;
      if DiagOn then
        DiagText := DiagLines;
    end;
    if (Speed > 0) and not MenuOpen then
    begin
      { --speed: sleep off whatever the chunk ran ahead of the wall clock }
      Inc(SpeedSteps, Chunk);
      SpeedDue := SpeedT0 + (SpeedSteps * 1000) div Speed;
      if GetTickCount64 < SpeedDue then
        Sleep(SpeedDue - GetTickCount64)
      else if GetTickCount64 > SpeedDue + 500 then
      begin
        { far behind (a slow host): do not try to catch up in a burst }
        SpeedT0 := GetTickCount64;
        SpeedSteps := 0;
      end;
    end;
    { The display refreshes at most every FRAME_MS of wall time, not after
      every chunk: decoding the screen text and converting the 1024x800
      bitmap took ~40% of the run when done per chunk.  --app skips the
      text decode once there is nothing left to --autotype. }
    if (Vid <> nil) and (GetTickCount64 >= NextFrame) then
    begin
      if GetTickCount64 > NextFrame + 100 then
        NextFrame := GetTickCount64;   { far behind: do not burst }
      NextFrame := NextFrame + FRAME_STEPS_MS[FrameIdx];
      FrameIdx := (FrameIdx + 1) mod 3;
      { monitor display: full-screen repaint of the video console }
      T := '';
      CurRow := -1;
      CurCol := -1;
      if AppMode and AutoTyped then
        { window only: no text wanted }
      else if Vid is THiResConsole then
      begin
        { The kernel font only appears once the kernel is in RAM, and an
          early hit can be a wrong base, so keep checking.  Re-checking a
          known base is cheap; a full memory scan is not (about a second),
          so while no font is found scan at most every 3 s of wall time -
          scanning every chunk slowed the hires boot ~10x. }
        if FontBase <> $FFFFFFFF then
          FontBase := THiResConsole(Vid).LoadKernelFont(C.Mem, FontBase)
        else if GetTickCount64 >= NextFontScan then
        begin
          FontBase := THiResConsole(Vid).LoadKernelFont(C.Mem, $A3AE6);
          NextFontScan := GetTickCount64 + 3000;
        end;
        if FontBase <> $FFFFFFFF then
          T := THiResConsole(Vid).KernelTextJoined
        else
          T := THiResConsole(Vid).TextJoined;
      end
      else if Vid is TLoresConsole then
      begin
        { 6545 cursor address R14/R15, in the same cell units as the start
          address R12/R13 [S: Rockwell R6545 data sheet] }
        LCols := TLoresConsole(Vid).Crtc.Regs[1];
        LAddr := TLoresConsole(Vid).Crtc.CursorAddress;
        LStart := TLoresConsole(Vid).Crtc.StartAddress;
        if (LCols > 0) and (LAddr >= LStart) then
        begin
          CurRow := (LAddr - LStart) div LCols;
          CurCol := (LAddr - LStart) mod LCols;
        end;
        { Coherent writes the console in its own cell order (the suites'
          ConsoleTextJoined); before the kernel runs, show the ROM's }
        T := TLoresConsole(Vid).ConsoleTextJoined;
        if Trim(T) = '' then
          T := TLoresConsole(Vid).TextJoined;
      end;
      if not AppMode then
        PaintScreen(T, CurRow, CurCol);
      { --autotype: the kernel parked idle ($300FC2) for a few chunks in a
        row with a shell prompt as the last thing on screen = booted and
        waiting for a command.  Typed once per boot (again after F2). }
      if not AutoTyped then
      begin
        { {$B+} evaluates every operand, so no short-circuit index guard }
        { the last printable character on screen (the cursor cell and
          padding are blanks or control bytes) }
        Prompt := T;
        while Prompt <> '' do
        begin
          if Prompt[Length(Prompt)] in [#33..#126] then
            Break;
          SetLength(Prompt, Length(Prompt) - 1);
        end;
        { the hi-res kernel-font decode shows the prompt row next to the
          cursor as '?', so '?' counts too; the unchanged screen over 10
          idle chunks (2M steps) keeps boot-time noise from matching }
        if (C.Pc = $300FC2) and (Prompt <> '') and (T = PrevT) then
        begin
          if (Prompt[Length(Prompt)] in ['#', '$', '?']) or
             ((AutoType = '') and (Prompt[Length(Prompt)] = ':')) then
            Inc(AutoIdle)
          else
            AutoIdle := 0;
        end
        else
          AutoIdle := 0;
        PrevT := T;
        if AutoIdle >= 10 then
        begin
          AutoTyped := True;
          if AutoType <> '' then
          begin
            for J := 1 to Length(AutoType) do
              InjectChar(AutoType[J]);
            InjectChar(#13);
          end;
        end;
      end;
      Inc(DiagFrames);
      {$IFDEF HAS_SDL}
      if SdlWin <> nil then
      begin
        if MenuOpen then
          MenuText := MenuLines
        else
          MenuText := '';
        { DiagText is rebuilt once a second (below), so the overlay does
          not force a full redraw every frame }
        if not DiagOn then
          DiagText := ''
        else if DiagText = '' then
          DiagText := DiagLines;
        SdlWin.SetOverlays(MenuText, DiagText);
        if Vid is THiResConsole then
        begin
          if SdlWin.Present1bpp(PByte(THiResConsole(Vid).Vram), SCANLINE) then
            Inc(DiagDrawn);
        end
        else
        begin
          RasteriseLores(TLoresConsole(Vid));
          if SdlWin.Present1bpp(@LoresFb[0], LR_PITCH) then
            Inc(DiagDrawn);
        end;
      end;
      {$ENDIF}
    end
    else if (Vid = nil) and (B.SccConsole <> nil) then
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
  {$IFDEF HAS_SDL}
  if not RestartReq then
    FreeAndNil(SdlWin);
  {$ENDIF}
  FreeAndNil(Feeder);
  SccIn := nil;
  if AppMode then
    WriteLn('c900p: window closed, final PC $', IntToHex(C.Pc, 6))
  else
  begin
    if Vid <> nil then
      LeaveVideoScreen(T)
    else
      RawOut(#13#10);
    RawOut('final PC $' + IntToHex(C.Pc, 6) + #13#10);
  end;
end;

begin
  Feeder := nil;
  Mouse := nil;
  RebootKeep := False;
  NewHd := '';
  DiagOn := False;
  ShownWelcome := False;
  InvertOn := False;
  C := nil;
  B := nil;
  {$IFDEF HAS_SDL}
  SdlWin := nil;
  {$ENDIF}
  Config := 'server';
  RomPath := '';
  RomLo := '';
  RomHi := '';
  Hd := '';
  Fd := '';
  RamKb := 1024;
  Steps := 100000;
  Chunk := 200000;
  Speed := 0;
  CpuClockMhz := 10.0;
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
    { 10 MHz by default (the C900 as announced; the shipped machine ran
      at 6 MHz, --cpu-clock 6): the CPU gets MHZ/6 the instructions per
      clock tick }
    CpuClockMhz := StrToFloatDef(NextVal('--cpu-clock'), 10.0);
    if (CpuClockMhz < 1) or (CpuClockMhz > 60) then
      Usage;
    CioClockPermille := Round(CpuClockMhz * 1000 / 6);
    Speed := StrToIntDef(NextVal('--speed'), 0);
    Turbo := StrToIntDef(NextVal('--turbo'), 1);
    AppTurbo := Turbo;
    if HasFlag('--flat-out') then
      AppTurbo := 0;
    GameKeys := HasFlag('--game-keys');
    if (Turbo < 1) or (Turbo > 16) then
      Usage;
    CioTickScale := Turbo;
    if (Speed > 0) and (NextVal('--chunk') = '') then
      Chunk := Speed div 50;
    if Chunk = 0 then
      Chunk := 1;
    DoConsole := HasFlag('--console');
    DoTrace := HasFlag('--trace');
    DoInteractive := HasFlag('--interactive');
    DoScreen := HasFlag('--screen');
    Persist := HasFlag('--persist');
    DoRestore := HasFlag('--restore');
    AppMode := HasFlag('--app');
    InvertOn := HasFlag('--invert');
    Arrows := NextVal('--arrows');
    AutoType := NextVal('--autotype');
    if AppMode then
      DoInteractive := True;
    { default to the real terminal size (Crt reads it at start-up) }
    if ScreenWidth > 0 then
      TermCols := ScreenWidth;
    if ScreenHeight > 0 then
      TermRows := ScreenHeight;
    TermCols := StrToIntDef(NextVal('--termcols'), TermCols);
    TermRows := StrToIntDef(NextVal('--termrows'), TermRows);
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
  if AppMode then
  begin
    {$IFDEF HAS_SDL}
    if Config = 'server' then
    begin
      WriteLn('error: --app needs a video config (hires or lores): the ',
        'window is its only display');
      Halt(2);
    end;
    {$ELSE}
    WriteLn('error: --app needs the SDL window (build with USE_SDL=1)');
    Halt(2);
    {$ENDIF}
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
  if DoRestore and (Hd <> '') and FileExists(WorkPath) then
  begin
    DeleteFile(WorkPath);
    WriteLn('c900p: --restore: deleted ', WorkPath, '; starting from ', Hd);
  end;
  BootMachine;
  if DoInteractive then
  begin
    repeat
      RunInteractive;
      if RestartReq then
      begin
        if RebootKeep then
        begin
          SaveHardDisk;
          if NewHd <> '' then
          begin
            Hd := NewHd;
            NewHd := '';
          end;
          WriteLn('c900p: rebooting (hard disk ', Hd, ')');
        end
        else
        begin
          DiscardHardDisk;
          WriteLn('c900p: hard disk restored to ', Hd, '; rebooting');
        end;
        RebootKeep := False;
        Flush(Output);
        FreeAndNil(Mouse);   { it holds the old board's SCC }
        B.Free;   { the board's destructor uses the core, so it goes first }
        C.Free;
        BootMachine;
      end;
    until not RestartReq;
    SaveHardDisk;
  end
  else
  begin
    RunSteps(Steps);
    SaveHardDisk;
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
      begin
        if Trim(TLoresConsole(B.Video).ConsoleTextJoined) <> '' then
          Write(TLoresConsole(B.Video).ConsoleTextJoined)
        else
          Write(TLoresConsole(B.Video).TextJoined);
      end;
      WriteLn('--- end screen ---');
    end;
    WriteLn('final PC $', IntToHex(C.Pc, 6));
  end;
  C.Free;
end.

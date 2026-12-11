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
  CIO1 (C900P.Keyboard: capitals and shifted symbols as Shift make/break,
  Backspace/DEL as the Delete key $0E, Ctrl-letter via Ctrl), console
  transcript streamed as it is produced.  Ctrl-] quits; Ctrl-D goes to
  the guest (it is how a Coherent 0.7.3 user logs out).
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
  C900P.Keyboard in 'C900P.Keyboard.pas',
  C900P.Scc in 'C900P.Scc.pas';

const
  DefaultHd    = 'assets/Coherent.0.7.3.Vol1.Hi.Res.bin';
  DefaultRomLo = 'assets/roms/EPROM_C_900_boot-L_V_1.0.bin';
  DefaultRomHi = 'assets/roms/EPROM_C_900_boot-H_V_1.0.bin';

var
  Config, RomPath, RomLo, RomHi, Hd, Fd: string;
  RamKb: Integer;
  Steps, Chunk: LongWord;
  CpuClockMhz: Double;
  DoConsole, DoTrace, DoInteractive: Boolean;
  C: TCore;
  B: TBoard;
  I: LongWord;
  Feeder: TKeyFeeder;

procedure Usage;
begin
  WriteLn('usage: c900p [--config server|hires|lores] [--rom PATH]');
  WriteLn('           [--rom-lo PATH --rom-hi PATH] [--hd PATH] [--fd PATH]');
  WriteLn('           [--ram-kb N] [--steps N] [--console] [--trace]');
  WriteLn('           [--cpu-clock MHZ]');
  WriteLn('       c900p --interactive [same machine opts] [--chunk N]');
  WriteLn('  --interactive  live keyboard (Ctrl-] quits), console streams');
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
    if Feeder <> nil then
      Feeder.Service;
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
procedure RunInteractive;
var
  Kbd: TZ8036CIO;
  Ch: Char;
  Ev: TKeyEvents;
  J: LongWord;
  T: string;
  LastLen: LongInt;
  Quit: Boolean;
begin
  Kbd := TZ8036CIO(B.Keyboard);
  if Kbd = nil then
  begin
    WriteLn('c900p: no keyboard device on this config');
    Halt(2);
  end;
  Feeder := TKeyFeeder.Create(Kbd);
  WriteLn('c900p: interactive mode - Ctrl-] quits');
  WriteLn('c900p: log out of Coherent with Ctrl-D (exit does not end an interactive 0.7.3 shell)');
  Flush(Output);
  LastLen := 0;
  Quit := False;
  while not Quit do
  begin
    while KeyPressed do
    begin
      Ch := ReadKey;
      if IsHostQuitKey(Ch) then
        Quit := True
      else if Ch = #0 then
        ReadKey   { Crt extended key (arrows, F-keys): not mapped [TBD] }
      else if KeyEvents(Ch, Ev) then
        Feeder.Add(Ev);
    end;
    if Quit then
      Break;
    RunSteps(Chunk);
    if B.SccConsole <> nil then
    begin
      T := TSccConsole(B.SccConsole).Text;
      if Length(T) > LastLen then
      begin
        Write(Copy(T, LastLen + 1, Length(T) - LastLen));
        Flush(Output);
        LastLen := Length(T);
      end;
    end;
  end;
  WriteLn;
  FreeAndNil(Feeder);
end;

var
  Img: array of Byte;
  Fs: TFileStream;
  N: Int64;
begin
  Feeder := nil;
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
  end;
  if not ((Config = 'server') or (Config = 'hires') or (Config = 'lores')) then
  begin
    WriteLn('error: --config must be server, hires or lores');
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
    WriteLn('final PC $', IntToHex(C.Pc, 6));
  end;
  C.Free;
end.

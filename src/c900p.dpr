{$mode objfpc}{$H+}{$B+}
program c900p;

{ Command-line entry point (ports c900/cli.py). Boots a machine config
  and runs a fixed number of board steps, then optionally prints the SCC
  console transcript and the final PC.

  usage: c900p [--config server|hires|lores] [--rom-lo PATH] [--rom-hi PATH]
               [--hd PATH] [--fd PATH] [--ram-kb N] [--steps N] [--console]
               [--cpu-clock MHZ]
  The ROM pair given with --rom-lo/--rom-hi is interleaved into the 32 KB
  read-only window (even bytes from boot-H, odd from boot-L; see
  C900P.Loader). }

uses
  SysUtils, C900P.Cpu.K, C900P.Cpu, C900P.Board, C900P.Machine, C900P.Scc;

var
  Config, RomLo, RomHi, Hd, Fd: string;
  RamKb, Steps: LongWord;
  CpuClockMhz: Double;
  DoConsole: Boolean;
  C: TCore;
  B: TBoard;
  I: LongWord;
  A: string;

procedure Usage;
begin
  WriteLn('usage: c900p [--config server|hires|lores] [--rom-lo PATH] ' +
    '[--rom-hi PATH]');
  WriteLn('           [--hd PATH] [--fd PATH] [--ram-kb N] [--steps N] ' +
    '[--console] [--cpu-clock MHZ]');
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

begin
  Config := 'server';
  RomLo := '';
  RomHi := '';
  Hd := '';
  Fd := '';
  RamKb := 1024;
  Steps := 100000;
  CpuClockMhz := 6.0;
  DoConsole := False;
  if ParamCount > 0 then
  begin
    if (ParamStr(1) = '-h') or (ParamStr(1) = '--help') then
      Usage;
    Config := NextVal('--config');
    RomLo := NextVal('--rom-lo');
    RomHi := NextVal('--rom-hi');
    Hd := NextVal('--hd');
    Fd := NextVal('--fd');
    RamKb := StrToIntDef(NextVal('--ram-kb'), 1024);
    Steps := StrToIntDef(NextVal('--steps'), 100000);
    CpuClockMhz := StrToFloatDef(NextVal('--cpu-clock'), 6.0);
    DoConsole := (ParamStr(1) = '--console');
    for I := 1 to ParamCount do
      if ParamStr(I) = '--console' then
        DoConsole := True;
  end;
  if not ((Config = 'server') or (Config = 'hires') or (Config = 'lores')) then
  begin
    WriteLn('error: --config must be server, hires or lores');
    Usage;
  end;
  MakeMachine(Config, C, B, Hd, Fd, RomLo, RomHi, RamKb);
  B.CpuClockHz := Round(CpuClockMhz * 1000000);
  for I := 1 to Steps do
    B.Step;
  if DoConsole and (B.SccConsole <> nil) then
    Write(TSccConsole(B.SccConsole).Text);
  WriteLn('final PC $', IntToHex(C.Pc, 6));
  C.Free;
end.

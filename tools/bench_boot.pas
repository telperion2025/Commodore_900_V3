{$mode objfpc}{$H+}{$B+}
program bench_boot;

{ Standalone kernel-boot perf harness (tools-side only; V3 perf campaign).
  Runs the boot-coherent gate R times (default 5), prints each rate and
  the median. Usage: bench_boot [runs] }

uses
  SysUtils, C900P.Cpu.K, C900P.Board, z8001_kit;

var
  Runs, R, I: Integer;
  C: TCore;
  B: TBoard;
  T0, Ms: Int64;
  Steps: Int64;
  Rates: array of Double;

begin
  Runs := 5;
  if ParamCount >= 1 then
    Runs := StrToIntDef(ParamStr(1), 5);
  if not HaveAssets then
  begin
    WriteLn('bench_boot: assets/roms or Coherent image missing - skipping');
    Halt(0);
  end;
  SetLength(Rates, Runs);
  for R := 0 to Runs - 1 do
  begin
    { A new machine for each run, so that every run does the same work. }
    MakeServerRoms(C, B);
    Steps := 0;
    T0 := GetTickCount64;  { milliseconds }
    { The kernel reaches its first HALT after about seven million steps.
      The limit only stops a boot that went wrong. }
    for I := 1 to 12000000 do
    begin
      B.Step;
      Inc(Steps);
      if C.Halt then
        Break;
    end;
    Ms := GetTickCount64 - T0;
    { Guard against a division by zero when a run was too short to measure. }
    if Ms > 0 then
      Rates[R] := Steps * 1000.0 / Ms
    else
      Rates[R] := 0;
    WriteLn('run ', R + 1, ': ', Steps, ' steps in ', Ms, ' ms = ',
      FormatFloat('0.00', Rates[R] / 1e6), 'M steps/s',
      ' halt=', Ord(C.Halt), ' pc=', IntToHex(C.Pc, 6));
    C.Free;
  end;
  { median (insertion sort; one spare slot as swap temp) }
  SetLength(Rates, Runs + 1);
  for R := 1 to Runs - 1 do
  begin
    I := R;
    while (I > 0) and (Rates[I - 1] > Rates[I]) do
    begin
      Rates[Runs] := Rates[I - 1];
      Rates[I - 1] := Rates[I];
      Rates[I] := Rates[Runs];
      Dec(I);
    end;
  end;
  WriteLn('median: ', FormatFloat('0.00', Rates[(Runs - 1) div 2] / 1e6),
    'M steps/s over ', Runs, ' runs');
end.

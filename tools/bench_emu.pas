{$mode objfpc}{$H+}{$B+}
program bench_emu;

{ Classic-benchmark view of the emulated C900 (tools-side only).
  Runs two workloads and reports the emulated machine's speed in
  classic terms:
    - kernel boot: real Coherent 0.7.3 boot to the idle HALT (wall time)
    - JR self-loop: peak dispatch rate on a bare core (MIPS ceiling)
  Derived metrics per run: emulated MIPS (steps/s = instructions/s, since
  the port is instruction-accurate Tier 1), x real C900 (~1 MIPS: Z8001
  at 6 MHz, multi-cycle instructions), x 6 MHz clock (1 instr/clock
  ceiling), x Python oracle (~130k steps/s). }

uses
  SysUtils, C900P.Cpu.K, C900P.Cpu, C900P.Board, z8001_kit;

{ Boot Coherent Runs times and print the speed of each run. This is a mix
  of all kinds of instructions, with memory management and devices. }
procedure BenchBoot(Runs: Integer);
var
  R, I: Integer;
  C: TCore;
  B: TBoard;
  T0, Ms: Int64;
  Steps: Int64;
  Rate: Double;
begin
  WriteLn('--- workload: kernel boot (server config, ROMs + Coherent Vol1) ---');
  for R := 1 to Runs do
  begin
    MakeServerRoms(C, B);
    Steps := 0;
    T0 := GetTickCount64;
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
    if Ms > 0 then
      Rate := Steps * 1000.0 / Ms
    else
      Rate := 0;
    WriteLn('run ', R, ': ', Steps, ' steps in ', Ms, ' ms = ',
      FormatFloat('0.00', Rate / 1e6), 'M steps/s  |  boot wall ',
      FormatFloat('0.00', Ms / 1000.0), ' s  |  emu ',
      FormatFloat('0.00', Rate / 1e6), ' MIPS  |  x real C900 ~1MIPS ',
      FormatFloat('0.00', Rate / 1e6), '  |  x 6MHz clock ',
      FormatFloat('0.00', Rate / 6e6), '  |  x Python ',
      FormatFloat('0.0', Rate / 130e3));
    C.Free;
  end;
end;

{ Run five million cheap instructions on a processor without a board around
  it, to show how fast the emulator can fetch and dispatch at best. }
procedure BenchJr(Runs: Integer);
var
  R, I: Integer;
  C: TCore;
  T0, Ms: Int64;
  Rate: Double;
begin
  WriteLn('--- workload: JR self-loop (bare core, peak dispatch) ---');
  for R := 1 to Runs do
  begin
    C := Fresh;
    { JR with the condition "always" (8) and the distance FE, which is -2.
      Note: the distance counts words from the NEXT instruction, so a jump
      to itself would need FF (-1). With FE the jump goes to 0FFE, and from
      there the processor runs through memory that holds only zeros, which
      it decodes as ADDB RH0,#0. So the figure that this workload prints is
      really the speed of ADDB with an immediate operand. }
    Load(C, [AsmWord('ZE_cccc_dsp8', -1, -1, -1, 8, -1, 0, -1, -1, -1, $FE)],
      $1000);
    C.Pc := $1000;
    T0 := GetTickCount64;
    for I := 1 to 5000000 do
      Step(C);
    Ms := GetTickCount64 - T0;
    if Ms > 0 then
      Rate := 5000000 * 1000.0 / Ms
    else
      Rate := 0;
    WriteLn('run ', R, ': 5000000 steps in ', Ms, ' ms = ',
      FormatFloat('0.00', Rate / 1e6), 'M steps/s  |  peak emu ',
      FormatFloat('0.00', Rate / 1e6), ' MIPS  |  x real C900 ~1MIPS ',
      FormatFloat('0.00', Rate / 1e6), '  |  x 6MHz clock ',
      FormatFloat('0.00', Rate / 6e6), '  |  x Python ',
      FormatFloat('0.0', Rate / 130e3));
    C.Free;
  end;
end;

var
  Runs: Integer;
begin
  Runs := 3;
  if ParamCount >= 1 then
    Runs := StrToIntDef(ParamStr(1), 3);
  if HaveAssets then
    BenchBoot(Runs)
  else
    WriteLn('assets/roms missing - boot workload skipped (fresh-clone mode)');
  BenchJr(Runs);
end.

{$mode objfpc}{$H+}{$B+}
program run_all;

{ Suite runner (ports tests/run_all.py). House print format:
  '<suite>: <n> pass, <n> fail, <n> skipped'; exits nonzero if any
  suite fails or crashes.

  With no arguments every suite runs. Suite names as arguments (e.g.
  `run_all aux-scc`) run only those suites; an unknown name is an error
  (exit 2), so a gate can never pass by selecting nothing.
}

uses
  SysUtils, C900P.Cpu.K, C900P.Cpu, z8001_kit,
  test_conformance in 'test_conformance.pas',  { instruction set, group by group }
  test_edge in 'test_edge.pas',  { flag corners and limits }
  test_block_io in 'test_block_io.pas',  { INIB, OUTIB and their repeat forms }
  test_mmu_wiring in 'test_mmu_wiring.pas',  { MMU ports seen from the CPU }
  test_z8010 in 'test_z8010.pas',  { the MMU chip by itself }
  test_board_reset in 'test_board_reset.pas',  { ROM, RAM and reset }
  test_trap_ack in 'test_trap_ack.pas',  { trap entry and return }
  test_cio in 'test_cio.pas',  { keyboard, timer and serial chips }
  test_crtc in 'test_crtc.pas',  { text-screen controller chip }
  test_aux_scc in 'test_aux_scc.pas',  { extra serial chips }
  test_pdmac in 'test_pdmac.pas',  { hard disk and floppy card }
  test_boot_coherent in 'test_boot_coherent.pas',  { ROM and kernel boot }
  test_login_shell in 'test_login_shell.pas',  { typing at a real shell }
  test_video_lores in 'test_video_lores.pas',  { text screen }
  test_video_hires in 'test_video_hires.pas',  { bitmap screen }
  test_hires in 'test_hires.pp',  { stand-alone bitmap screen unit }
  test_hd_persist in 'test_hd_persist.pas';  { --persist and --restore }

{ Names accepted on the command line. A suite is added in three places: the
  uses list above, this array and the main program below. }
const
  SuiteNames: array[0..16] of string = ('conformance', 'edge', 'block-io',
    'mmu-wiring', 'mmu', 'board', 'trap-ack', 'cio', 'crtc', 'aux-scc',
    'pdmac', 'boot-coherent', 'login-shell', 'video-lores', 'video-hires',
    'hires', 'hd-persist');

var
  Worst: Integer;  { exit code: 1 as soon as one suite fails }

{ True when the suite Name must run: no arguments select every suite. }
function Want(const Name: string): Boolean;
var
  I: Integer;
begin
  if ParamCount = 0 then
    Exit(True);
  for I := 1 to ParamCount do
    if ParamStr(I) = Name then
      Exit(True);
  Result := False;
end;

{ Rejects misspelt suite names before anything runs. }
procedure CheckArgs;
var
  I, J: Integer;
  Known: Boolean;
begin
  for I := 1 to ParamCount do
  begin
    Known := False;
    for J := Low(SuiteNames) to High(SuiteNames) do
      if ParamStr(I) = SuiteNames[J] then
        Known := True;
    if not Known then
    begin
      WriteLn('run_all: unknown suite ''', ParamStr(I), '''');
      Halt(2);
    end;
  end;
end;

procedure PerfSmoke;
{ M6 synthetic perf smoke (spec 01 section 11: report steps/s in the
  run summary): a JR-always self-loop on a bare core exercises the
  fetch -> dispatch -> branch hot loop. Informational only; the hard
  >=6.5M steps/s gate lives on the ROM-gated kernel-boot gate. }
var
  C: TCore;
  T0, Ms: Int64;
  I: LongWord;
  Rate: Double;
begin
  { JR with condition 8 ("always") and distance -2 words jumps to itself,
    so the CPU spins on one instruction. }
  C := Fresh;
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
  WriteLn('perf-smoke (synthetic jr loop): ',
    FormatFloat('0.00', Rate / 1e6), 'M steps/s');
  C.Free;
end;

begin
  { Order matters only for reading the log: quick chip tests come first,
    and the ones that boot a whole system come last. }
  CheckArgs;
  Worst := 0;
  // nested ifs: under complete boolean evaluation (B+) an 'and' would
  // run every suite even when it is not selected
  if Want('conformance') then
    if RunConformance <> 0 then
      Worst := 1;
  if Want('edge') then
    if RunEdge <> 0 then
      Worst := 1;
  if Want('block-io') then
    if RunBlockIO <> 0 then
      Worst := 1;
  if Want('mmu-wiring') then
    if RunMmuWiring <> 0 then
      Worst := 1;
  if Want('mmu') then
    if RunZ8010 <> 0 then
      Worst := 1;
  if Want('board') then
    if RunBoardReset <> 0 then
      Worst := 1;
  if Want('trap-ack') then
    if RunTrapAck <> 0 then
      Worst := 1;
  if Want('cio') then
    if RunCio <> 0 then
      Worst := 1;
  if Want('crtc') then
    if RunCrtc <> 0 then
      Worst := 1;
  if Want('hd-persist') then
    if RunHdPersist <> 0 then
      Worst := 1;
  if Want('aux-scc') then
    if RunAuxScc <> 0 then
      Worst := 1;
  if Want('pdmac') then
    if RunPdmac <> 0 then
      Worst := 1;
  if Want('boot-coherent') then
    if RunBootCoherent <> 0 then
      Worst := 1;
  if Want('login-shell') then
    if RunLoginShell <> 0 then
      Worst := 1;
  if Want('video-lores') then
    if RunVideoLores <> 0 then
      Worst := 1;
  if Want('video-hires') then
    if RunVideoHires <> 0 then
      Worst := 1;
  if Want('hires') then
    if RunHires <> 0 then
      Worst := 1;
  if ParamCount = 0 then  { the timing means little in a partial run }
    PerfSmoke;
  WriteLn;
  WriteLn('=== c900p test summary ===');
  if Worst = 0 then
    WriteLn('ALL SUITES GREEN')
  else
    WriteLn('SUITES RED');
  Halt(Worst);  { a failure must reach the shell and CI }
end.

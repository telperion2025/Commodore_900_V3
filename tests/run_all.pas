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
  test_conformance in 'test_conformance.pas',
  test_edge in 'test_edge.pas',
  test_block_io in 'test_block_io.pas',
  test_mmu_wiring in 'test_mmu_wiring.pas',
  test_z8010 in 'test_z8010.pas',
  test_board_reset in 'test_board_reset.pas',
  test_trap_ack in 'test_trap_ack.pas',
  test_cio in 'test_cio.pas',
  test_crtc in 'test_crtc.pas',
  test_aux_scc in 'test_aux_scc.pas',
  test_pdmac in 'test_pdmac.pas',
  test_boot_coherent in 'test_boot_coherent.pas',
  test_login_shell in 'test_login_shell.pas',
  test_video_lores in 'test_video_lores.pas',
  test_video_hires in 'test_video_hires.pas',
  test_hires in 'test_hires.pp',
  test_hd_persist in 'test_hd_persist.pas';

const
  SuiteNames: array[0..16] of string = ('conformance', 'edge', 'block-io',
    'mmu-wiring', 'mmu', 'board', 'trap-ack', 'cio', 'crtc', 'aux-scc',
    'pdmac', 'boot-coherent', 'login-shell', 'video-lores', 'video-hires',
    'hires', 'hd-persist');

var
  Worst: Integer;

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
  if ParamCount = 0 then
    PerfSmoke;
  WriteLn;
  WriteLn('=== c900p test summary ===');
  if Worst = 0 then
    WriteLn('ALL SUITES GREEN')
  else
    WriteLn('SUITES RED');
  Halt(Worst);
end.

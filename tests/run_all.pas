{$mode objfpc}{$H+}{$B+}
program run_all;

{ Suite runner (ports tests/run_all.py). House print format:
  '<suite>: <n> pass, <n> fail, <n> skipped'; exits nonzero if any
  suite fails or crashes.
}

uses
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
  test_video_hires in 'test_video_hires.pas';

var
  Worst: Integer;

begin
  Worst := 0;
  if RunConformance <> 0 then
    Worst := 1;
  if RunEdge <> 0 then
    Worst := 1;
  if RunBlockIO <> 0 then
    Worst := 1;
  if RunMmuWiring <> 0 then
    Worst := 1;
  if RunZ8010 <> 0 then
    Worst := 1;
  if RunBoardReset <> 0 then
    Worst := 1;
  if RunTrapAck <> 0 then
    Worst := 1;
  if RunCio <> 0 then
    Worst := 1;
  if RunCrtc <> 0 then
    Worst := 1;
  if RunAuxScc <> 0 then
    Worst := 1;
  if RunPdmac <> 0 then
    Worst := 1;
  if RunBootCoherent <> 0 then
    Worst := 1;
  if RunLoginShell <> 0 then
    Worst := 1;
  if RunVideoLores <> 0 then
    Worst := 1;
  if RunVideoHires <> 0 then
    Worst := 1;
  WriteLn;
  WriteLn('=== c900p test summary ===');
  if Worst = 0 then
    WriteLn('ALL SUITES GREEN')
  else
    WriteLn('SUITES RED');
  Halt(Worst);
end.

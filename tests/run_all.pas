{$mode objfpc}{$H+}{$B+}
program run_all;

{ Suite runner (ports tests/run_all.py). House print format:
  '<suite>: <n> pass, <n> fail, <n> skipped'; exits nonzero if any
  suite fails or crashes. At M0 only the conformance stub is present
  and it is red by design.
}

uses
  test_conformance in 'test_conformance.pas';

var
  Worst: Integer;

begin
  Worst := 0;
  if RunConformance <> 0 then
    Worst := 1;
  WriteLn;
  WriteLn('=== c900p test summary ===');
  if Worst = 0 then
    WriteLn('ALL SUITES GREEN')
  else
    WriteLn('SUITES RED (expected at M0; green required from M1)');
  Halt(Worst);
end.

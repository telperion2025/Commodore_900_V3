{$mode objfpc}{$H+}
unit test_conformance;

{ Conformance suite stub (Phase A, M1 gate: 129 checks green at the
  identical Python count). At M0 the vectors are ported as data
  (conformance_data.inc) but no assertions are wired, so the suite is
  RED BY DESIGN and RunConformance returns 1.
}

interface

function RunConformance: Integer;

implementation

uses
  C900P.Cpu;

{$i conformance_data.inc}

function RunConformance: Integer;
begin
  WriteLn('conformance: 0 pass, 0 fail, ', Length(ConfVectors),
    ' skipped');
  WriteLn('SUITE RED: vectors ported as data; assertions land in M1 ',
    '(gate: 129 pass, identical to Python @ 0c58b81)');
  Result := 1;
end;

end.

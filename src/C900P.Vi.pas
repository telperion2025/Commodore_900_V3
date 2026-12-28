{$mode objfpc}{$H+}{$B+}
unit C900P.Vi;

{ VI source interface (moved out of C900P.Board so the device units can
  implement it without a unit cycle; the board keeps the poll law). }

interface

type
  { Interrupt-capable devices implement this; the board polls them in
    the VI priority order. }
  IViSource = interface
    ['{7E5A2C10-1B2D-4E3F-9A01-C900B0A2D001}']
    function PaInterrupt: Integer;          { keyboard Port A, -1 = none }
    function Ct3Interrupt: Integer;         { 100 Hz tick, -1 = none }
    function RxbInt: Boolean;               { SCC channel-B Rx pending }
    function SccVector: Integer;
    function ViPending: Boolean;            { PDMAC completion (one-shot) }
    function Pending: Boolean;              { any line above could fire }
    function NeedsTick: Boolean;            { false for no-op Tick devices }
    { The CPU has taken this device's interrupt. }
    procedure ClearVi;
    procedure Tick;                         { CIO counter-timers advance }
  end;

implementation

end.

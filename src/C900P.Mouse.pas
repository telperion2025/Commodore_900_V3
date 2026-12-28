{$mode objfpc}{$H+}{$B+}
unit C900P.Mouse;

{ External serial mouse: a late-1980s Genius-style 3-button mouse in its
  Mouse Systems (PC Mouse) mode, plugged into one of the C900's existing
  serial ports. Nothing inside the C900 is invented here: this is a
  period peripheral at the far end of an RS-232 cable, and the C900 only
  sees bytes arriving at an SCC receiver like any terminal's.

  Mouse Systems 5-byte packet, 1200 baud 8N1 [S: Mouse Systems PC Mouse
  protocol, widely documented; Genius GM-6 family default mode]:

    byte 0: 1 0 0 0 0 L M R   sync, button bits are 0 = PRESSED
    byte 1: X1  signed 8-bit delta since the last report
    byte 2: Y1  signed 8-bit delta, positive = UP
    byte 3: X2  second delta pair (movement during the packet)
    byte 4: Y2

  Pacing: 1200 baud 8N1 = 120 bytes/s. At the C900's ~1 MIPS that is
  ~8300 instructions per byte; BYTE_STEPS paces delivery in emulated
  instruction steps so the Coherent tty driver sees a realistic rate.
  The SCC model holds one received byte; a byte is never dropped here
  (the mouse waits while RxAvail is set), so pacing is the only
  timing law. }

interface

uses
  C900P.Scc;

{ The bits are also the bit positions in the packet's first byte. }
const
  MOUSE_BYTE_STEPS = 8300;   { 1200 baud at ~1 MIPS [S: arithmetic above] }
  MOUSE_BTN_LEFT   = 4;
  MOUSE_BTN_MIDDLE = 2;
  MOUSE_BTN_RIGHT  = 1;

type
  TSerialMouse = class(TObject)
  private
    FQueue: array of Byte;  { packet bytes still to send }
    FHead: LongInt;  { the next one }
    FCountdown: LongInt;  { steps until the next byte may go }
    FButtons: Byte;  { buttons as last reported }
    procedure Push(B: Byte);
  public
    Scc: TSccConsole;   { the SCC chip whose channel B the cable plugs into }
    ByteSteps: LongInt;  { steps per byte; the tests shorten it }
    Delivered: QWord;   { bytes the C900 has taken from the wire so far }
    constructor Create(AScc: TSccConsole);
    { queue one report: DX right-positive, DY DOWN-positive (screen
      sense; the wire's up-positive Y is applied here). Large moves are
      split across as many packets as needed. }
    procedure Report(DX, DY: LongInt; Buttons: Byte);
    { Report a movement with the buttons unchanged. }
    procedure Move(DX, DY: LongInt);
    { Report a change of buttons with no movement. }
    procedure SetButtons(Buttons: Byte);
    { advance N emulated steps; delivers at most one byte per
      ByteSteps when the receiver is free }
    procedure Pump(N: LongInt);
    function Pending: LongInt;
    { drop everything not yet sent (a queue nobody is reading) }
    procedure Clear;
    property Buttons: Byte read FButtons;
  end;

implementation

constructor TSerialMouse.Create(AScc: TSccConsole);
begin
  inherited Create;
  Scc := AScc;
  ByteSteps := MOUSE_BYTE_STEPS;
  FCountdown := 0;
  FHead := 0;
  FButtons := 0;
  Delivered := 0;
end;

procedure TSerialMouse.Clear;
begin
  SetLength(FQueue, 0);
  FHead := 0;
end;

procedure TSerialMouse.Push(B: Byte);
begin
  SetLength(FQueue, Length(FQueue) + 1);
  FQueue[High(FQueue)] := B;
end;

{ Limit a delta to what one signed byte holds. -128 is avoided to keep the
  range symmetrical. }
function Clamp(V: LongInt): LongInt;
begin
  if V > 127 then
    Result := 127
  else if V < -127 then
    Result := -127
  else
    Result := V;
end;

procedure TSerialMouse.Report(DX, DY: LongInt; Buttons: Byte);
var
  X1, Y1, X2, Y2: LongInt;
begin
  FButtons := Buttons and 7;
  DY := -DY;  { wire sense: positive = up }
  { A packet carries two deltas for each axis. Halve the movement between
    them, and send further packets for whatever does not fit. The loop runs
    at least once, so a report of buttons alone still sends a packet. }
  repeat
    X1 := Clamp(DX div 2);
    Y1 := Clamp(DY div 2);
    X2 := Clamp(DX - X1);
    Y2 := Clamp(DY - Y1);
    { Sync bits, with the button bits inverted because 0 means pressed. }
    Push($80 or ((not FButtons) and 7));
    Push(Byte(ShortInt(X1)));
    Push(Byte(ShortInt(Y1)));
    Push(Byte(ShortInt(X2)));
    Push(Byte(ShortInt(Y2)));
    Dec(DX, X1 + X2);
    Dec(DY, Y1 + Y2);
  until (DX = 0) and (DY = 0);
end;

procedure TSerialMouse.Move(DX, DY: LongInt);
begin
  Report(DX, DY, FButtons);
end;

procedure TSerialMouse.SetButtons(Buttons: Byte);
begin
  Report(0, 0, Buttons);
end;

function TSerialMouse.Pending: LongInt;
begin
  Result := Length(FQueue) - FHead;
end;

procedure TSerialMouse.Pump(N: LongInt);
begin
  { Nothing to send; reuse the memory. }
  if FHead >= Length(FQueue) then
  begin
    if FHead > 0 then
    begin
      SetLength(FQueue, 0);
      FHead := 0;
    end;
    Exit;
  end;
  Dec(FCountdown, N);
  if FCountdown > 0 then
    Exit;
  if Scc.Ch[CH_B].RxAvail then
    Exit;  { receiver still holds the previous byte: the mouse waits }
  Scc.SendB(FQueue[FHead]);
  Inc(FHead);
  Inc(Delivered);
  FCountdown := ByteSteps;
end;

end.

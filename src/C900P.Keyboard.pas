{$mode objfpc}{$H+}{$B+}
unit C900P.Keyboard;

{ C900 keyboard: host characters -> scan-code key events (ports
  c900/keyboard.py of the Python oracle).

  The console keyboard sends scan codes, not ASCII; the Coherent kernel's
  keyboard ISR translates them through its own key table (ktab) and keeps
  the modifier state itself. Typing a character is therefore a sequence
  of key events: a modifier make, the key's make, the modifier's break.

  Evidence [C: Python oracle docs/07 s15.7]: the Coherent 0.7.3 kernel
  ktab (logical 3E:4E9C, four bytes per scan code: flags, normal, shift,
  ctrl) gives every mapping below; flags $40 mark the modifiers ($1D
  Ctrl, $2A left Shift, $36 right Shift, $38 Alt) and $08 the locks ($3A
  Caps Lock). The boot ROM's getchar tables agree for every printable
  code. Codes are IBM PC/XT set-1 positions; the MCU sends $01-$62
  [S: PyReveng3 CBM900 keyboard EPROM TABLE at $F8C]. Releases reach the
  kernel through the CIO (TZ8036CIO.Release: PCDATA bit 2) [C].

  TKeyFeeder paces events into the CIO1 channel for live input: one event
  at a time, each only after the previous one was consumed and the
  machine has run SettleSteps more steps (the kernel ISR clears the PACS
  IP after consuming a key; an event injected inside that window loses
  its interrupt [C: login-shell suite].) }

interface

uses
  SysUtils, C900P.Cio;

const
  SC_ESC       = $01;
  SC_BACKSPACE = $0E;  { ktab normal $08, ctrl $7F [C] }
  SC_TAB       = $0F;
  SC_ENTER     = $1C;
  SC_CTRL      = $1D;  { ktab flags $40, modifier bit $10 [C] }
  SC_LSHIFT    = $2A;  { ktab flags $40, modifier bit $01 [C] }
  SC_RSHIFT    = $36;  { ktab flags $40, modifier bit $02 [C] }
  SC_STAR      = $37;  { '*' (normal column) [C]; $36 is right Shift }
  SC_ALT       = $38;  { ktab flags $40, modifier bit $20 [C] }
  SC_SPACE     = $39;
  SC_CAPSLOCK  = $3A;  { ktab flags $08 (lock) [C] }

  FEED_SETTLE_STEPS = 100000;

  { The host key that quits c900p --interactive. It must not be a key
    the guest needs: Coherent 0.7.3's interactive sh ignores the exit
    builtin (exit only sets the status; documented in the Coherent 3.1
    manual, exit(1), and visible in the 0.7.3 /bin/sh code for longjmp
    code 8), so end-of-file, Ctrl-D, is the only way to log out. Ctrl-]
    (the telnet escape) is free: KeyEvents cannot type it. }
  HOST_QUIT_KEY = #$1D;

type
  { One key going down or up. }
  TKeyEvent = record
    Code: Byte;
    IsBreak: Boolean;
  end;
  TKeyEvents = array of TKeyEvent;

  { Paces key events into the CIO1 keyboard channel. }
  TKeyFeeder = class
  private
    FQueue: TKeyEvents;  { events still to send }
    FHead: Integer;  { the next one }
    FIdle: LongWord;  { steps since the keyboard was last busy }
    FKbd: TZ8036CIO;  { the chip that receives them }
  public
    SettleSteps: LongWord;  { steps to wait between events }
    constructor Create(AKbd: TZ8036CIO);
    { Queue events for sending. }
    procedure Add(const Ev: TKeyEvents);
    { True while anything is queued or unread. }
    function Busy: Boolean;
    { call once per machine step }
    procedure Service;
  end;

{ One host character -> its key events. False for a character the C900
  keyboard cannot type. Unshifted keys are a make only; shifted
  characters are wrapped in left-Shift make/break; control characters
  $01-$1A (other than BS/TAB/LF/CR) are wrapped in Ctrl make/break. }
function KeyEvents(Ch: Char; out Ev: TKeyEvents): Boolean;
{ True for the host key that quits interactive mode (HOST_QUIT_KEY). }
function IsHostQuitKey(Ch: Char): Boolean;
{ A string -> the flat event list; raises on an untypeable character. }
function TextEvents(const S: string): TKeyEvents;
{ Hand one event to the CIO (make = Press, break = Release). }
procedure SendEvent(Kbd: TZ8036CIO; const E: TKeyEvent);

implementation

const
  { The four rows of the keyboard, left to right, without and with Shift.
    Scan codes run in order along a row, so a key's code is its row's base
    plus its position. }
  ROW_NORMAL: array[0..3] of string = (
    '1234567890-=', 'qwertyuiop[]', 'asdfghjkl;''`', '\zxcvbnm,./');
  ROW_SHIFT: array[0..3] of string = (
    '!@#$%^&*()_+', 'QWERTYUIOP{}', 'ASDFGHJKL:"~', '|ZXCVBNM<>?');
  ROW_BASE: array[0..3] of Byte = ($02, $10, $1E, $2B);

{ The scan code of Ch in one of the row sets, or -1. }
function RowCode(const Rows: array of string; Ch: Char): Integer;
var
  R, P: Integer;
begin
  Result := -1;
  for R := 0 to High(Rows) do
  begin
    P := Pos(Ch, Rows[R]);
    if P > 0 then
      Exit(ROW_BASE[R] + P - 1);
  end;
end;

{ The scan code of a character that needs no Shift, or -1. }
function NormalCode(Ch: Char): Integer;
begin
  case Ch of
    ' ': Result := SC_SPACE;
    '*': Result := SC_STAR;
    #13, #10: Result := SC_ENTER;
    #9: Result := SC_TAB;
    #8, #127: Result := SC_BACKSPACE;  { host DEL = the C900 Delete key }
    #27: Result := SC_ESC;
  else
    Result := RowCode(ROW_NORMAL, Ch);
  end;
end;

{ Append one event. }
procedure Put(var Ev: TKeyEvents; Code: Byte; IsBreak: Boolean);
begin
  SetLength(Ev, Length(Ev) + 1);
  Ev[High(Ev)].Code := Code;
  Ev[High(Ev)].IsBreak := IsBreak;
end;

function KeyEvents(Ch: Char; out Ev: TKeyEvents): Boolean;
var
  Code: Integer;
begin
  Ev := nil;
  Code := NormalCode(Ch);
  { A plain key. No release is sent; the guest does not need it. }
  if Code >= 0 then
  begin
    Put(Ev, Code, False);
    Exit(True);
  end;
  { A shifted key: Shift down, the key, Shift up. }
  Code := RowCode(ROW_SHIFT, Ch);
  if Code >= 0 then
  begin
    Put(Ev, SC_LSHIFT, False);
    Put(Ev, Code, False);
    Put(Ev, SC_LSHIFT, True);
    Exit(True);
  end;
  { A control character: Ctrl held around the letter it stands for. }
  if (Ord(Ch) >= 1) and (Ord(Ch) <= 26) then
  begin
    Code := RowCode(ROW_NORMAL, Chr(Ord(Ch) + $60));
    Put(Ev, SC_CTRL, False);
    Put(Ev, Code, False);
    Put(Ev, SC_CTRL, True);
    Exit(True);
  end;
  Result := False;
end;

function IsHostQuitKey(Ch: Char): Boolean;
begin
  Result := Ch = HOST_QUIT_KEY;
end;

function TextEvents(const S: string): TKeyEvents;
var
  I, J: Integer;
  Ev: TKeyEvents;
begin
  Result := nil;
  for I := 1 to Length(S) do
  begin
    if not KeyEvents(S[I], Ev) then
      raise Exception.Create('cannot type character ' + IntToStr(Ord(S[I])) +
        ' on the C900 keyboard');
    for J := 0 to High(Ev) do
      Put(Result, Ev[J].Code, Ev[J].IsBreak);
  end;
end;

procedure SendEvent(Kbd: TZ8036CIO; const E: TKeyEvent);
begin
  if E.IsBreak then
    Kbd.Release(Chr(E.Code))
  else
    Kbd.Press(Chr(E.Code));
end;

constructor TKeyFeeder.Create(AKbd: TZ8036CIO);
begin
  inherited Create;
  FKbd := AKbd;
  FQueue := nil;
  FHead := 0;
  { Start as if already settled, so the first key goes without a wait. }
  FIdle := FEED_SETTLE_STEPS;
  SettleSteps := FEED_SETTLE_STEPS;
end;

procedure TKeyFeeder.Add(const Ev: TKeyEvents);
var
  J: Integer;
begin
  for J := 0 to High(Ev) do
    Put(FQueue, Ev[J].Code, Ev[J].IsBreak);
end;

function TKeyFeeder.Busy: Boolean;
begin
  Result := (FHead < Length(FQueue)) or FKbd.KeyPending;
end;

procedure TKeyFeeder.Service;
begin
  { The guest has not read the last key yet. }
  if FKbd.KeyPending then
  begin
    FIdle := 0;
    Exit;
  end;
  { It has, but the interrupt handler needs time to finish. }
  if FIdle < SettleSteps then
  begin
    Inc(FIdle);
    Exit;
  end;
  if FHead < Length(FQueue) then
  begin
    SendEvent(FKbd, FQueue[FHead]);
    Inc(FHead);
    FIdle := 0;
    { All sent: release the memory. }
    if FHead = Length(FQueue) then
    begin
      FQueue := nil;
      FHead := 0;
    end;
  end;
end;

end.

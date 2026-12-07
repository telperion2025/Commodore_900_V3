{$mode objfpc}{$H+}{$B+}
unit C900P.Scc;

{ Z8030 SCC serial console, Tier 3 (spec 01 section 6.2; ports
  c900/serial.py). Register decode: chan = AD5 (1 = A, 0 = B console),
  reg = AD4:AD1 unless the channel's WR0 pointer is non-zero (then the
  pointer wins for one access and auto-resets). One register law per
  chip; the Aux terminal-mux chips are the same class at configurable
  block bases (0x0300/0x0380, +0x0600/0x0680 on character configs).
}

interface

uses
  Classes, C900P.Bus, C900P.Vi;

const
  SCC_BASE    = $0100;
  SCC_REG_LO  = $0101;
  SCC_REG_HI  = $013F;
  RR0_IDLE  = $6C;
  RX_READY  = $01;
  RR1_IDLE  = $01;
  TX_EMPTY  = $04;
  RX_SRC    = $02;

  CH_A = 1;
  CH_B = 0;

  SCC_STATUS = SCC_REG_LO;
  SCC_DATA   = $0111;

type
  TSccChan = record
    Wr: array[0..15] of Byte;
    Ptr: Byte;
    RxAvail: Boolean;
    RxData: Byte;
  end;

  TSccConsole = class(TBusDevice, IViSource)
  public
    Base: LongWord;
    Ch: array[0..1] of TSccChan;
    Output: array of Byte;
    constructor Create(ABase: LongWord = SCC_BASE);
    function Text: string;
    procedure Send(ACh: Char);
    procedure SendB(AByte: Byte);
    function Vector: Byte;
    { IViSource (RxbInt/SccVector double as the public interrupt law) }
    function PaInterrupt: Integer;
    function Ct3Interrupt: Integer;
    function RxbInt: Boolean;
    function SccVector: Integer;
    function ViPending: Boolean;
    function Pending: Boolean;
    function NeedsTick: Boolean;
    procedure ClearVi;
    procedure Tick;
    { TBusDevice }
    function RangeLo: LongWord; override;
    function RangeHi: LongWord; override;
    function Read(Mode, Addr: LongWord): Byte; override;
    procedure Write(Mode, Addr: LongWord; Value: Byte); override;
  private
    function RegOf(Addr: LongWord; out Chan, AddrReg: Integer): Boolean;
  end;

implementation

uses
  SysUtils, C900P.Cpu.K;

constructor TSccConsole.Create(ABase: LongWord);
var
  C: Integer;
  R: Integer;
begin
  inherited Create;
  if ((ABase and $7F) <> 0) or (ABase > $FF80) then
    raise EMachineError.CreateFmt('bad SCC base 0x%04x', [ABase]);
  Base := ABase;
  for C := 0 to 1 do
  begin
    for R := 0 to 15 do
      Ch[C].Wr[R] := 0;
    Ch[C].Ptr := 0;
    Ch[C].RxAvail := False;
    Ch[C].RxData := 0;
  end;
  SetLength(Output, 0);
end;

function TSccConsole.Text: string;
var
  I: Integer;
begin
  SetLength(Result, Length(Output));
  for I := 0 to High(Output) do
    Result[I + 1] := Chr(Output[I]);
end;

procedure TSccConsole.SendB(AByte: Byte);
begin
  Ch[CH_B].RxData := AByte and $FF;
  Ch[CH_B].RxAvail := True;
end;

procedure TSccConsole.Send(ACh: Char);
begin
  SendB(Ord(ACh));
end;

function TSccConsole.Vector: Byte;
begin
  Result := Ch[CH_B].Wr[2];
end;

function TSccConsole.RegOf(Addr: LongWord; out Chan, AddrReg: Integer): Boolean;
begin
  Result := ((Addr and not $7F) = Base);
  if Result then
  begin
    Chan := (Addr shr 5) and 1;
    AddrReg := (Addr shr 1) and $0F;
  end;
end;

function TSccConsole.RxbInt: Boolean;
var
  B: ^TSccChan;
begin
  B := @Ch[CH_B];
  Result := ((B^.Wr[9] and $08) <> 0) and B^.RxAvail and
            ((B^.Wr[1] and $18) <> 0);
end;

function TSccConsole.SccVector: Integer;
var
  V: Integer;
begin
  V := Ch[CH_B].Wr[2];
  if not RxbInt then
    Result := V
  else if (Ch[CH_B].Wr[9] and $10) <> 0 then
    Result := (V and $8F) or (RX_SRC shl 4)
  else
    Result := (V and $F1) or (RX_SRC shl 1);
end;

function TSccConsole.PaInterrupt: Integer;
begin
  Result := -1;
end;

function TSccConsole.Ct3Interrupt: Integer;
begin
  Result := -1;
end;

function TSccConsole.ViPending: Boolean;
begin
  Result := False;
end;

function TSccConsole.NeedsTick: Boolean;
begin
  Result := False;
end;

function TSccConsole.Pending: Boolean;
begin
  { exact RxbInt, inlined to keep the per-step board poll at one call }
  Result := ((Ch[CH_B].Wr[9] and $08) <> 0) and Ch[CH_B].RxAvail and
            ((Ch[CH_B].Wr[1] and $18) <> 0);
end;

procedure TSccConsole.ClearVi;
begin
end;

procedure TSccConsole.Tick;
begin
end;



function TSccConsole.RangeLo: LongWord;
begin
  Result := Base;
end;

function TSccConsole.RangeHi: LongWord;
begin
  Result := Base + $7F;
end;

function TSccConsole.Read(Mode, Addr: LongWord): Byte;
var
  Chan, AddrReg, Reg: Integer;
begin
  if not RegOf(Addr, Chan, AddrReg) then
    Exit($00);
  if Ch[Chan].Ptr <> 0 then
    Reg := Ch[Chan].Ptr
  else
    Reg := AddrReg and $0F;
  Ch[Chan].Ptr := 0;
  case Reg of
    0: if Ch[Chan].RxAvail then
         Result := RR0_IDLE or RX_READY
       else
         Result := RR0_IDLE;
    1: Result := RR1_IDLE;
    2: if Chan = CH_B then
         Result := Byte(SccVector)
       else
         Result := Ch[Chan].Wr[2];
    3: if (Chan = CH_A) and RxbInt then
         Result := $04
       else
         Result := $00;
    8: if Ch[Chan].RxAvail then
       begin
         Ch[Chan].RxAvail := False;
         Result := Ch[Chan].RxData;
       end
       else
         Result := $00;
  else
    Result := Ch[Chan].Wr[Reg and $0F];
  end;
end;

procedure TSccConsole.Write(Mode, Addr: LongWord; Value: Byte);
var
  Chan, AddrReg, Reg: Integer;
  Ptr, Cmd: Byte;
begin
  Value := Value and $FF;
  if not RegOf(Addr, Chan, AddrReg) then
    Exit;
  if Ch[Chan].Ptr <> 0 then
    Reg := Ch[Chan].Ptr
  else
    Reg := AddrReg and $0F;
  Ch[Chan].Ptr := 0;
  if Reg = 0 then
  begin
    Ptr := Value and $07;
    Cmd := (Value shr 3) and $07;
    if Cmd = 1 then
      Ch[Chan].Ptr := Ptr or $08
    else
      Ch[Chan].Ptr := Ptr;
    Exit;
  end;
  if Reg = 8 then
  begin
    if Chan = CH_B then
    begin
      SetLength(Output, Length(Output) + 1);
      Output[High(Output)] := Value;
    end;
    Exit;
  end;
  Ch[Chan].Wr[Reg and $0F] := Value;
  if (Reg = 2) or (Reg = 9) then
  begin
    Ch[CH_A].Wr[Reg] := Value;
    Ch[CH_B].Wr[Reg] := Value;
  end;
end;

end.

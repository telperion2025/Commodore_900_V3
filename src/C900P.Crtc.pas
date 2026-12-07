{$mode objfpc}{$H+}{$B+}
unit C900P.Crtc;

{ MOS 6545-1 CRT controller register model + character-clock counters
  (spec 01 section 6.3; ports c900/video/crtc6545.py, [S] data sheet).
  5-bit address register; R0-R11 write-only; R12-R17 read back with
  6/8-bit masks; status VBLANK 0x40 / LPEN 0x20 (clears on R16/R17
  read); /RES clears scan counters, not the register file.
}

interface

uses
  Classes, C900P.Bus;

const
  NUM_REGS = 32;
  LAST_MODELLED_REG = 17;

  ST_VBLANK = $40;
  ST_LPEN   = $20;

  R8_ADDR_RC  = $04;
  R8_DE_SKEW  = $10;
  R8_CUR_SKEW = $20;

  R10_BLINK_ENABLE = $20;
  R10_BLINK_32     = $40;

  LORES_REG_PORT    = $0410;
  LORES_DATA_PORT   = $0412;
  LORES_STROBE_PORT = $0418;

  ROM_HD6845_PARAMS: array[0..15] of Word = (
    $0061, $0150, $0252, $030F, $0419, $0506, $0619, $0719,
    $0802, $090D, $0A0B, $0B0C, $0C00, $0D00, $0E00, $0F00);

type
  TCrtc6545 = class(TBusDevice)
  public
    Regs: array[0..NUM_REGS - 1] of Byte;
    Addr: Byte;
    AddrPort, DataPort, StrobePort: LongWord;
    Wired: Boolean;
    LpStrobeSeen: Boolean;
    HCount, Row, Ra, Ma: LongWord;
    RowStartMa: LongWord;
    DisplayEnable, Hsync, Vsync, InVblank: Boolean;
    constructor Create(AAddrPort: LongWord = 0; ADataPort: LongWord = 0;
      AStrobePort: LongWord = 0);
    function StartAddress: LongWord;
    function CursorAddress: LongWord;
    function LightPen: LongWord;
    procedure LoadRomParams;
    procedure SelectRegister(Value: Byte);
    procedure WriteData(Value: Byte);
    function ReadData: Byte;
    function ReadStatus: Byte;
    procedure ResetCounters;
    procedure LpStrobe;
    procedure Tick;
    { TBusDevice }
    function RangeLo: LongWord; override;
    function RangeHi: LongWord; override;
    function Read(Mode, AAddr: LongWord): Byte; override;
    procedure Write(Mode, AAddr: LongWord; Value: Byte); override;
  private
    function VsyncLineWindow: Boolean;
    procedure EndOfLine(ScanLines, RowsTotal: LongWord);
    procedure EndOfField;
  end;

implementation

constructor TCrtc6545.Create(AAddrPort, ADataPort, AStrobePort: LongWord);
var
  I: Integer;
begin
  inherited Create;
  for I := 0 to NUM_REGS - 1 do
    Regs[I] := 0;
  Addr := 0;
  AddrPort := AAddrPort;
  DataPort := ADataPort;
  StrobePort := AStrobePort;
  Wired := (AAddrPort <> 0) and (ADataPort <> 0);
  LpStrobeSeen := False;
  HCount := 0;
  Row := 0;
  Ra := 0;
  Ma := 0;
  RowStartMa := 0;
  DisplayEnable := False;
  Hsync := False;
  Vsync := False;
  InVblank := False;
end;

function TCrtc6545.StartAddress: LongWord;
begin
  Result := ((Regs[12] and $3F) shl 8) or Regs[13];
end;

function TCrtc6545.CursorAddress: LongWord;
begin
  Result := ((Regs[14] and $3F) shl 8) or Regs[15];
end;

function TCrtc6545.LightPen: LongWord;
begin
  Result := ((Regs[16] and $3F) shl 8) or Regs[17];
end;

procedure TCrtc6545.LoadRomParams;
var
  I: Integer;
begin
  for I := 0 to 15 do
  begin
    SelectRegister(ROM_HD6845_PARAMS[I] shr 8);
    WriteData(ROM_HD6845_PARAMS[I] and $FF);
  end;
end;

procedure TCrtc6545.SelectRegister(Value: Byte);
begin
  Addr := Value and $1F;
end;

procedure TCrtc6545.WriteData(Value: Byte);
const
  Masks: array[0..17] of Byte = (
    $FF, $FF, $FF, $FF, $7F, $1F, $7F, $7F,
    $FF, $1F, $7F, $1F, $3F, $FF, $3F, $FF, $3F, $FF);
var
  N: Integer;
begin
  Value := Value and $FF;
  N := Addr;
  if N > LAST_MODELLED_REG then
  begin
    Regs[N] := Value;
    Exit;
  end;
  Regs[N] := Value and Masks[N];
end;

function TCrtc6545.ReadData: Byte;
var
  N: Integer;
begin
  N := Addr;
  if (N >= 12) and (N <= 17) then
  begin
    if (N = 16) or (N = 17) then
      LpStrobeSeen := False;
    Result := Regs[N];
  end
  else
    Result := $00;
end;

function TCrtc6545.ReadStatus: Byte;
begin
  Result := 0;
  if InVblank then
    Result := Result or ST_VBLANK;
  if LpStrobeSeen then
    Result := Result or ST_LPEN;
end;

procedure TCrtc6545.ResetCounters;
begin
  HCount := 0;
  Row := 0;
  Ra := 0;
  Ma := 0;
  RowStartMa := StartAddress;
  DisplayEnable := False;
  Hsync := False;
  Vsync := False;
  InVblank := False;
  LpStrobeSeen := False;
end;

procedure TCrtc6545.LpStrobe;
begin
  Regs[16] := (Ma shr 8) and $3F;
  Regs[17] := Ma and $FF;
  LpStrobeSeen := True;
end;

function TCrtc6545.VsyncLineWindow: Boolean;
var
  Width: LongWord;
begin
  Width := Regs[3] shr 4;
  if Width = 0 then
    Width := 16;
  Result := Ra < Width;
end;

procedure TCrtc6545.Tick;
var
  HTotal, HDisp, ScanLines, RowsTotal: LongWord;
begin
  HTotal := Regs[0] + 1;
  HDisp := Regs[1];
  ScanLines := Regs[9] + 1;
  RowsTotal := Regs[4] + 1;
  DisplayEnable := (HCount < HDisp) and (Row < Regs[6]) and
                   (not InVblank);
  Hsync := (Regs[2] <= HCount) and
           (HCount < Regs[2] + (Regs[3] and $0F) + 1);
  Vsync := (Row = Regs[7]) and VsyncLineWindow;
  if DisplayEnable then
    Ma := (Ma + 1) and $3FFF;
  HCount := HCount + 1;
  if HCount >= HTotal then
  begin
    HCount := 0;
    EndOfLine(ScanLines, RowsTotal);
  end;
end;

procedure TCrtc6545.EndOfLine(ScanLines, RowsTotal: LongWord);
begin
  Ra := Ra + 1;
  if Row >= RowsTotal then
  begin
    if Ra >= Regs[5] then
      EndOfField;
    Exit;
  end;
  if Ra < ScanLines then
  begin
    Ma := RowStartMa;
    Exit;
  end;
  Ra := 0;
  Row := Row + 1;
  if Row >= Regs[6] then
    InVblank := True;
  if Row < RowsTotal then
  begin
    RowStartMa := (RowStartMa + Regs[1]) and $3FFF;
    Ma := RowStartMa;
  end
  else if Regs[5] = 0 then
    EndOfField;
end;

procedure TCrtc6545.EndOfField;
begin
  Row := 0;
  Ra := 0;
  InVblank := False;
  RowStartMa := StartAddress;
  Ma := RowStartMa;
end;

function TCrtc6545.RangeLo: LongWord;
begin
  Result := AddrPort;
end;

function TCrtc6545.RangeHi: LongWord;
begin
  if StrobePort <> 0 then
    Result := StrobePort
  else
    Result := DataPort;
end;

function TCrtc6545.Read(Mode, AAddr: LongWord): Byte;
begin
  if not Wired then
    Exit($00);
  if AAddr = AddrPort then
    Result := ReadStatus
  else if AAddr = DataPort then
    Result := ReadData
  else
    Result := $00;
end;

procedure TCrtc6545.Write(Mode, AAddr: LongWord; Value: Byte);
begin
  if not Wired then
    Exit;
  if AAddr = AddrPort then
    SelectRegister(Value)
  else if AAddr = DataPort then
    WriteData(Value)
  else if (StrobePort <> 0) and (AAddr = StrobePort) then
    LpStrobe;
end;

end.

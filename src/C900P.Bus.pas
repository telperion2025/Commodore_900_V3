{$mode objfpc}{$H+}
unit C900P.Bus;

{ System bus scaffolding (spec 01 section 4, ports c900/bus.py).

  I/O dispatch law [C]: the FIRST attached device whose port range
  contains the address handles the cycle, so specific devices must be
  attached before bus-wide ones (mirrors the Python dict order). An
  I/O cycle with no responder reads $00 and drops the write (open-bus
  asymmetry vs memory's $FF is deliberate - see c900/bus.py).
}

interface

uses
  Classes;

const
  IO_OPEN_BUS = $00;

type
  TBusDevice = class abstract(TObject)
  public
    function RangeLo: LongWord; virtual; abstract;
    function RangeHi: LongWord; virtual; abstract;
    function Read(Mode, Addr: LongWord): Byte; virtual; abstract;
    procedure Write(Mode, Addr: LongWord; Value: Byte); virtual; abstract;
    { Word cycles: devices that are byte-wide only (e.g. the Z8010 SIO
      window) override these to raise; others keep the legacy
      oversized-byte behaviour (port of bus.py read_io_w/write_io_w). }
    function ReadW(Mode, Addr: LongWord): Word; virtual;
    procedure WriteW(Mode, Addr: LongWord; Value: Word); virtual;
  end;

  TBus = class(TObject)
  private
    FDevices: TList;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Attach(Dev: TBusDevice);
    function DeviceCount: Integer;
    function Device(I: Integer): TBusDevice;
    function ReadIO(Mode, Addr: LongWord): Byte;
    procedure WriteIO(Mode, Addr: LongWord; Value: Byte);
    function ReadIOW(Mode, Addr: LongWord): Word;
    procedure WriteIOW(Mode, Addr: LongWord; Value: Word);
  end;

implementation

constructor TBus.Create;
begin
  inherited Create;
  FDevices := TList.Create;
end;

destructor TBus.Destroy;
var
  I: Integer;
begin
  for I := 0 to FDevices.Count - 1 do
    TBusDevice(FDevices[I]).Free;
  FDevices.Free;
  inherited Destroy;
end;

procedure TBus.Attach(Dev: TBusDevice);
begin
  FDevices.Add(Dev);
end;

function TBus.DeviceCount: Integer;
begin
  Result := FDevices.Count;
end;

function TBus.Device(I: Integer): TBusDevice;
begin
  Result := TBusDevice(FDevices[I]);
end;

function TBus.ReadIO(Mode, Addr: LongWord): Byte;
var
  I: Integer;
  Dev: TBusDevice;
begin
  for I := 0 to FDevices.Count - 1 do
  begin
    Dev := TBusDevice(FDevices[I]);
    if (Addr >= Dev.RangeLo) and (Addr <= Dev.RangeHi) then
      Exit(Dev.Read(Mode, Addr));
  end;
  Result := IO_OPEN_BUS;
end;

procedure TBus.WriteIO(Mode, Addr: LongWord; Value: Byte);
var
  I: Integer;
  Dev: TBusDevice;
begin
  for I := 0 to FDevices.Count - 1 do
  begin
    Dev := TBusDevice(FDevices[I]);
    if (Addr >= Dev.RangeLo) and (Addr <= Dev.RangeHi) then
    begin
      Dev.Write(Mode, Addr, Value);
      Exit;
    end;
  end;
end;

function TBusDevice.ReadW(Mode, Addr: LongWord): Word;
begin
  Result := Read(Mode, Addr);
end;

procedure TBusDevice.WriteW(Mode, Addr: LongWord; Value: Word);
begin
  Write(Mode, Addr, Value and $FF);
end;

function TBus.ReadIOW(Mode, Addr: LongWord): Word;
var
  I: Integer;
  Dev: TBusDevice;
begin
  for I := 0 to FDevices.Count - 1 do
  begin
    Dev := TBusDevice(FDevices[I]);
    if (Addr >= Dev.RangeLo) and (Addr <= Dev.RangeHi) then
      Exit(Dev.ReadW(Mode, Addr));
  end;
  Result := IO_OPEN_BUS;
end;

procedure TBus.WriteIOW(Mode, Addr: LongWord; Value: Word);
var
  I: Integer;
  Dev: TBusDevice;
begin
  for I := 0 to FDevices.Count - 1 do
  begin
    Dev := TBusDevice(FDevices[I]);
    if (Addr >= Dev.RangeLo) and (Addr <= Dev.RangeHi) then
    begin
      Dev.WriteW(Mode, Addr, Value);
      Exit;
    end;
  end;
end;

end.

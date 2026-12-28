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
  { What an I/O read returns when no device claims the port. }
  IO_OPEN_BUS = $00;

type
  { Base class of everything on the I/O bus. A device says which ports it
    covers and handles byte reads and writes. Mode is 0 for standard I/O
    and 1 for Special I/O. }
  TBusDevice = class abstract(TObject)
  public
    { Non-reference-counted IUnknown: bus devices are owned by the
      bus device list (raw pointers), never by interface references,
      so _AddRef/_Release must not destroy them. Subclasses add
      IViSource for the VI chain. }
    function QueryInterface(constref IID: TGUID; out Obj): HResult; CDecl;
    function _AddRef: LongInt; CDecl;
    function _Release: LongInt; CDecl;
    { First and last port of the device's own range. }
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

  { The bus: an ordered list of devices with the port range each was
    attached at. }
  TBus = class(TObject)
  private
    FDevices: TList;  { devices, in attach order }
    FLo, FHi: array of LongWord;  { the port range of each entry in FDevices }
  public
    constructor Create;
    destructor Destroy; override;
    { A device may be attached under several ranges (CIO2 around the
      MMU port-lows; Aux SCC blocks split around them). }
    { The order of the calls sets the priority: earlier devices win where
      ranges overlap. }
    procedure Attach(Lo, Hi: LongWord; Dev: TBusDevice);
    { Access to the list, for the board's interrupt scan and the tests. }
    function DeviceCount: Integer;
    function Device(I: Integer): TBusDevice;
    function RangeLo(I: Integer): LongWord;
    function RangeHi(I: Integer): LongWord;
    { I/O cycles from the CPU, for byte and word. }
    function ReadIO(Mode, Addr: LongWord): Byte;
    procedure WriteIO(Mode, Addr: LongWord; Value: Byte);
    function ReadIOW(Mode, Addr: LongWord): Word;
    procedure WriteIOW(Mode, Addr: LongWord; Value: Word);
  end;

implementation

{ Standard COM-style lookup. The error value is E_NOINTERFACE. }
function TBusDevice.QueryInterface(constref IID: TGUID; out Obj): HResult; CDecl;
begin
  if GetInterface(IID, Obj) then
    Result := 0
  else
    Result := HResult($80004002);
end;

{ -1 is the usual answer for an object that is not reference counted. }
function TBusDevice._AddRef: LongInt; CDecl;
begin
  Result := -1;
end;

function TBusDevice._Release: LongInt; CDecl;
begin
  Result := -1;
end;

constructor TBus.Create;
begin
  inherited Create;
  FDevices := TList.Create;
end;

{ Frees every device once. A device attached under several ranges is in the
  list more than once, so only its first entry counts. The search looks at
  addresses and never into a device, so freed ones do no harm. }
destructor TBus.Destroy;
var
  I: Integer;
begin
  for I := 0 to FDevices.Count - 1 do
    if FDevices.IndexOf(FDevices[I]) = I then
      TBusDevice(FDevices[I]).Free;
  FDevices.Free;
  inherited Destroy;
end;

{ Add Dev for ports Lo to Hi, both included. }
procedure TBus.Attach(Lo, Hi: LongWord; Dev: TBusDevice);
begin
  FDevices.Add(Dev);
  SetLength(FLo, FDevices.Count);
  SetLength(FHi, FDevices.Count);
  FLo[FDevices.Count - 1] := Lo;
  FHi[FDevices.Count - 1] := Hi;
end;

function TBus.DeviceCount: Integer;
begin
  Result := FDevices.Count;
end;

function TBus.Device(I: Integer): TBusDevice;
begin
  Result := TBusDevice(FDevices[I]);
end;

function TBus.RangeLo(I: Integer): LongWord;
begin
  Result := FLo[I];
end;

function TBus.RangeHi(I: Integer): LongWord;
begin
  Result := FHi[I];
end;

{ Give the cycle to the first device whose range covers the port. }
function TBus.ReadIO(Mode, Addr: LongWord): Byte;
var
  I: Integer;
  Dev: TBusDevice;
begin
  for I := 0 to FDevices.Count - 1 do
  begin
    Dev := TBusDevice(FDevices[I]);
    if (Addr >= FLo[I]) and (Addr <= FHi[I]) then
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
    if (Addr >= FLo[I]) and (Addr <= FHi[I]) then
    begin
      Dev.Write(Mode, Addr, Value);
      Exit;
    end;
  end;
end;

{ Default word cycles: only the low byte takes part. }
function TBusDevice.ReadW(Mode, Addr: LongWord): Word;
begin
  Result := Read(Mode, Addr);
end;

procedure TBusDevice.WriteW(Mode, Addr: LongWord; Value: Word);
begin
  Write(Mode, Addr, Value and $FF);
end;

{ As ReadIO, for a word. }
function TBus.ReadIOW(Mode, Addr: LongWord): Word;
var
  I: Integer;
  Dev: TBusDevice;
begin
  for I := 0 to FDevices.Count - 1 do
  begin
    Dev := TBusDevice(FDevices[I]);
    if (Addr >= FLo[I]) and (Addr <= FHi[I]) then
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
    if (Addr >= FLo[I]) and (Addr <= FHi[I]) then
    begin
      Dev.WriteW(Mode, Addr, Value);
      Exit;
    end;
  end;
end;

end.

{$mode objfpc}{$H+}{$B+}
unit C900P.Board;

{ Board wiring (spec 01 section 5.3; ports c900/board.py): presence-aware
  physical memory install, the single-Z8010 translation path, the
  segment-trap acknowledge cycle, the level-sensitive VI daisy chain
  (keyboard > CT3 > every SCC in attach order > disk), and reset.
}

interface

uses
  Classes, C900P.Cpu.K, C900P.Cpu, C900P.Bus, C900P.Mmu, C900P.Vi,
  C900P.Cio, C900P.Scc, C900P.Hdc;

const
  CPU_CLOCK_ANNOUNCED_HZ = 10000000;

type
  TMmuEntry = record
    Mmu: TZ8010;
    PortLow: Byte;
    Name: string[24];
  end;

  TSegTrapLog = record
    Name: string[24];
    Ack: Word;
  end;

  TViSourceArray = array of IViSource;

  TBoard = class(TObject)
  public
    Cpu: TCore;
    Bus: TBus;
    Mem: TPhysicalMemory;
    CpuClockHz: LongWord;
    RamKb: Integer;
    Mmus: array of TMmuEntry;
    SegTrapLog: array of TSegTrapLog;
    { machine-assembly handles (set by C900P.Machine.MakeMachine) }
    Keyboard: TObject;
    SccConsole: TObject;
    Hdc: TObject;
    Video: TObject;
    AuxSccs: array of TObject;
    constructor Create(ACpu: TCore; ABus: TBus);
    destructor Destroy; override;
    function Xlate(Addr: LongWord; IsFetch, IsWrite: Boolean;
      var Suppress: Boolean): LongWord;
    procedure Step;
    procedure Run(Steps: LongWord);
    function Attach(Lo, Hi: LongWord; Dev: TBusDevice): TBusDevice;
    procedure AttachMemory(Lo, Hi: LongWord; Buf: C900P.Cpu.K.PByteArray;
      Size: LongWord);
    function AttachMmu(Mmu: TZ8010; PortLow: Byte; const Name: string): TZ8010SioBank;
    procedure Reset(const RomImage: array of Byte; ARamKb: Integer = 0); overload;
    procedure Reset; overload;
    { bus-side I/O callbacks wired into the CPU }
    function IoReadB(Mode, Port: LongWord): Byte;
    function IoReadW(Mode, Port: LongWord): Word;
    procedure IoWriteB(Mode, Port: LongWord; V: Byte);
    procedure IoWriteW(Mode, Port: LongWord; V: Word);
  private
    FBank: TZ8010SioBank;
    FLastViDisk: Boolean;
    { VI source cache: devices are attached at assembly time only, so the
      resolved IViSource list is built once per device-count change instead
      of a Supports()+SetLength per device per step }
    FViSrcs: TViSourceArray;
    { raw interface pointers for the per-step poll loop: reading an
      interface array element into a local costs an _AddRef/_Release
      pair per iteration; the devices are owned by the bus, so the hard
      pointer cast is safe and skips the refcount calls }
    FViRaw: array of Pointer;
    FViTick: array of Boolean;
    FViDevCount: Integer;
    { typed views for the per-step poll (static dispatch instead of
      interface vtable calls; filled in attach order, and since each VI
      line type is owned by exactly one device class, per-class loops
      preserve the exact cross-device priority order) }
    FCios: array of TZ8036CIO;
    FSccs: array of TSccConsole;
    FHdcs: array of THardDiskController;
    FMmu0: TZ8010;
    procedure AckSegmentTrap(I: Integer);
    function CollectViSources(var Srcs: TViSourceArray): Integer;
  end;

implementation

uses
  SysUtils;

constructor TBoard.Create(ACpu: TCore; ABus: TBus);
begin
  inherited Create;
  Cpu := ACpu;
  Bus := ABus;
  CpuClockHz := CPU_CLOCK_HZ;
  RamKb := 1024;
  SetLength(Mmus, 0);
  SetLength(SegTrapLog, 0);
  Mem := TPhysicalMemory.Create(ACpu.Mem);
  Cpu.Phys := Mem;
  Cpu.MemXlate := @Xlate;
  Cpu.FIoReadB := @IoReadB;
  Cpu.FIoReadW := @IoReadW;
  Cpu.FIoWriteB := @IoWriteB;
  Cpu.FIoWriteW := @IoWriteW;
  FBank := nil;
  FMmu0 := nil;
  FViDevCount := -1;
  SetLength(FViSrcs, 0);
end;

destructor TBoard.Destroy;
begin
  Cpu.MemXlate := nil;
  Cpu.Phys := nil;
  Mem.Free;
  inherited Destroy;
end;

function TBoard.Xlate(Addr: LongWord; IsFetch, IsWrite: Boolean;
  var Suppress: Boolean): LongWord;
var
  Seg, Off: LongWord;
  VtrFlags: Byte;
begin
  if FMmu0 = nil then
  begin
    Suppress := False;
    Result := Addr;
    Exit;
  end;
  Seg := (Addr shr 16) and $7F;
  Off := Addr and $FFFF;
  Result := FMmu0.Translate(Seg, Off, not Cpu.SysMode, IsWrite,
    IsFetch, False, 0, VtrFlags, Suppress);
  if IsFetch then
    FMmu0.NoteInstruction(Seg, Off);
end;

function TBoard.CollectViSources(var Srcs: TViSourceArray): Integer;
var
  I: Integer;
  Vi: IViSource;
begin
  SetLength(Srcs, 0);
  SetLength(FViRaw, 0);
  SetLength(FViTick, 0);
  SetLength(FCios, 0);
  SetLength(FSccs, 0);
  SetLength(FHdcs, 0);
  for I := 0 to Bus.DeviceCount - 1 do
    if Supports(Bus.Device(I), IViSource, Vi) then
    begin
      SetLength(Srcs, Length(Srcs) + 1);
      Srcs[High(Srcs)] := Vi;
      SetLength(FViRaw, Length(FViRaw) + 1);
      FViRaw[High(FViRaw)] := Pointer(Vi);
      SetLength(FViTick, Length(FViTick) + 1);
      FViTick[High(FViTick)] := Vi.NeedsTick;
      if Bus.Device(I) is TZ8036CIO then
      begin
        SetLength(FCios, Length(FCios) + 1);
        FCios[High(FCios)] := TZ8036CIO(Bus.Device(I));
      end
      else if Bus.Device(I) is TSccConsole then
      begin
        SetLength(FSccs, Length(FSccs) + 1);
        FSccs[High(FSccs)] := TSccConsole(Bus.Device(I));
      end
      else if Bus.Device(I) is THardDiskController then
      begin
        SetLength(FHdcs, Length(FHdcs) + 1);
        FHdcs[High(FHdcs)] := THardDiskController(Bus.Device(I));
      end;
    end;
  Result := Length(Srcs);
end;

{ not part of Step: the strings used here would give every step an
  exception frame }
procedure TBoard.AckSegmentTrap(I: Integer);
var
  Mmu: TZ8010;
  Ack: Byte;
begin
  Mmu := Mmus[I].Mmu;
  Ack := Mmu.Mode and $FF;
  Cpu.RequestSegmentTrap(Ack);
  if (GetEnvironmentVariable('C900_TRAPLOG') <> '') and not Cpu.SysMode then
    WriteLn(StdErr, Format('[traplog] step=%d SEGTRAP %s pc=%06x ack=%02x fcw=%04x vtr=%02x vseg=%02x voffhi=%02x iseg=%02x ioffhi=%02x',
      [Cpu.StepCount, Mmus[I].Name, Cpu.Pc, Ack, Cpu.Fcw, Mmu.Vtr, Mmu.VSeg, Mmu.VOffHi, Mmu.InstrSeg, Mmu.InstrOffHi]));
  if (GetEnvironmentVariable('C900_TRAPLOG') <> '') and not Cpu.SysMode and ((Mmu.Vtr and $20) = 0) then
    DumpUserRing;
  Mmu.SegmentTrap := False;
  SetLength(SegTrapLog, Length(SegTrapLog) + 1);
  SegTrapLog[High(SegTrapLog)].Name := Mmus[I].Name;
  SegTrapLog[High(SegTrapLog)].Ack := Ack;
end;

procedure TBoard.Step;
var
  I: Integer;
  HdcSrc: THardDiskController;
  AnyPending: Boolean;
  Vec: Integer;
begin
  if Cpu.TrapReq = 0 then
    for I := 0 to High(Mmus) do
      if Mmus[I].Mmu.SegmentTrap then
      begin
        AckSegmentTrap(I);
        Break;
      end;
  if Bus.DeviceCount <> FViDevCount then
  begin
    FViDevCount := Bus.DeviceCount;
    CollectViSources(FViSrcs);
  end;
  AnyPending := False;
  for I := 0 to High(FCios) do
  begin
    FCios[I].Tick;
    if FCios[I].Pending then
      AnyPending := True;
  end;
  for I := 0 to High(FSccs) do
    if FSccs[I].Pending then
      AnyPending := True;
  for I := 0 to High(FHdcs) do
    if FHdcs[I].Pending then
      AnyPending := True;
  FLastViDisk := False;
  Vec := -1;
  HdcSrc := nil;
  if AnyPending then
  begin
    for I := 0 to High(FCios) do
    begin
      Vec := FCios[I].PaInterrupt;
      if Vec >= 0 then
        Break;
    end;
    if Vec < 0 then
      for I := 0 to High(FCios) do
      begin
        Vec := FCios[I].Ct3Interrupt;
        if Vec >= 0 then
          Break;
      end;
    if Vec < 0 then
      for I := 0 to High(FSccs) do
      begin
        if FSccs[I].RxbInt then
        begin
          Vec := FSccs[I].SccVector;
          Break;
        end;
      end;
    if Vec < 0 then
      for I := 0 to High(FHdcs) do
      begin
        if FHdcs[I].ViPending then
        begin
          HdcSrc := FHdcs[I];
          Vec := $80;
          FLastViDisk := True;
          Break;
        end;
      end;
  end;
  Cpu.ViLine := False;
  if Vec >= 0 then
    Cpu.RequestVI(Vec and $FF);
  C900P.Cpu.Step(Cpu);
  if Cpu.ViTaken and FLastViDisk and (HdcSrc <> nil) then
    HdcSrc.ClearVi;
end;

procedure TBoard.Run(Steps: LongWord);
var
  I: LongWord;
begin
  for I := 1 to Steps do
    Step;
end;

function TBoard.Attach(Lo, Hi: LongWord; Dev: TBusDevice): TBusDevice;
begin
  Bus.Attach(Lo, Hi, Dev);
  Result := Dev;
end;

procedure TBoard.AttachMemory(Lo, Hi: LongWord;
  Buf: C900P.Cpu.K.PByteArray; Size: LongWord);
begin
  Mem.AddRegion(Lo, Hi, Buf, Size);
end;

function TBoard.AttachMmu(Mmu: TZ8010; PortLow: Byte; const Name: string): TZ8010SioBank;
begin
  if FBank = nil then
  begin
    FBank := TZ8010SioBank.Create;
    Attach(FBank.RangeLo, FBank.RangeHi, FBank);
  end;
  FBank.AttachMmu(Mmu, PortLow, Name);
  SetLength(Mmus, Length(Mmus) + 1);
  Mmus[High(Mmus)].Mmu := Mmu;
  Mmus[High(Mmus)].PortLow := PortLow;
  Mmus[High(Mmus)].Name := Name;
  FMmu0 := Mmu;
  Cpu.XlateEpoch := @Mmu.Rev;
  Result := FBank;
end;

procedure TBoard.Reset;
var
  E: array of Byte;
begin
  SetLength(E, 0);
  Reset(E, 0);
end;

procedure TBoard.Reset(const RomImage: array of Byte; ARamKb: Integer);
var
  I: LongWord;
begin
  if ARamKb <> 0 then
  begin
    if ARamKb mod 64 <> 0 then
      raise EMachineError.Create('ram_kb must be a multiple of 64');
    if (ARamKb < 64) or (ARamKb > 2048) then
      raise EMachineError.Create('ram_kb must be 64..2048');
    Self.RamKb := ARamKb;
  end;
  FillChar(Mem.Data^, MEM_SIZE, 0);
  Mem.RomSize := 0;
  if Length(RomImage) > 0 then
  begin
    if Length(RomImage) <> ROM_WINDOW then
      raise EMachineError.CreateFmt(
        'boot image must be the %x-byte ROM window (%d bytes given)',
        [ROM_WINDOW, Length(RomImage)]);
    for I := 0 to ROM_WINDOW - 1 do
      Mem.Data^[I] := RomImage[I];
    Mem.RomSize := ROM_WINDOW;
  end;
  Mem.RamSegLo := FIRST_RAM_SEG;
  Mem.RamSegHi := FIRST_RAM_SEG + RamKb div 64 - 1;
  Cpu.Reset;
end;

function TBoard.IoReadB(Mode, Port: LongWord): Byte;
begin
  Result := Bus.ReadIO(Mode, Port);
end;

function TBoard.IoReadW(Mode, Port: LongWord): Word;
begin
  Result := Bus.ReadIOW(Mode, Port);
end;

procedure TBoard.IoWriteB(Mode, Port: LongWord; V: Byte);
begin
  Bus.WriteIO(Mode, Port, V);
end;

procedure TBoard.IoWriteW(Mode, Port: LongWord; V: Word);
begin
  Bus.WriteIOW(Mode, Port, V);
end;

end.

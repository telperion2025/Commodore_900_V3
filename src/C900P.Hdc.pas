{$mode objfpc}{$H+}{$B+}
unit C900P.Hdc;

{ PDMAC disk card, Tier 1 (spec 01 section 6.5; ports
  c900/storage/hdc.py). One doorbell at I/O 0x0500-0x05FF (any nonzero
  write rings it); SASI-style 16-byte command blocks at physical
  addresses (no MMU): hard disk at cb (default 0x080000), floppy at
  cb+0x10. Armed convention: byte cb+0x0C == 0xFF. Completion writes
  the status at cb+0x0C and echoes +0x0D/+0x0E, and raises the disk VI
  flag (vector 0x80; the board delivers it one-shot). LBA-flat image
  container, short images zero-fill; geometry sidecar <image>.geom is
  nominal metadata only.
}

interface

uses
  Classes, C900P.Cpu.K, C900P.Bus, C900P.Vi;

const
  { Any port in this range is the doorbell. }
  PDMAC_PORT    = $0500;
  PDMAC_PORT_HI = $05FF;
  CB_DEFAULT    = $080000;  { default address of the hard disk's command block }
  FLOPPY_OFFSET = $10;  { the floppy's follows it }
  ARMED = $FF;  { status value that marks a command as waiting }

  { Status codes, as the guest finds them in the command block. }
  ST_OK         = $00;  { done, for commands that move no data }
  ST_DONE       = $80;  { done, data transferred }
  ST_BAD_OPCODE = $81;  { unknown command }
  ST_NOT_READY  = $92;  { no disk, or address out of range }

  { The interrupt vector for "command finished". }
  DISK_VI_VECTOR = $80;

  { The nominal hard disk: 612 cylinders, 4 heads, 17 sectors of 512 bytes,
    about 20 MB. }
  GEOM_CYL   = 612;
  GEOM_HEADS = 4;
  GEOM_SPT   = 17;
  GEOM_BPS   = 512;

type
  TByteArr = array of Byte;

  TGeometry = record
    Cyl, Heads, Spt, Bps: LongWord;
  end;

  { One command, as kept in CommandLog for the tests. }
  TCmdLogEntry = record
    Ctrl: string[2];  { 'hd' or 'fd' }
    Opcode: Byte;
    Lba, N, Dma: LongWord;  { first block, number of blocks, memory address }
  end;

  { One disk image, held whole in memory. Changes stay in memory unless the
    program calls SaveContents. }
  TDrive = class(TObject)
  public
    Image: TByteArr;  { the contents; empty = no disk }
    ImagePath: string;
    Sectors: LongWord;  { size in 512-byte blocks }
    Geometry: TGeometry;
    HasGeometry: Boolean;  { Geometry means something for this drive }
    { set by WriteBlocks, cleared by Load/LoadContents/SaveContents }
    Dirty: Boolean;
    constructor Create(const APath: string; ANominalGeom: Boolean);
    { Insert the image file APath. An empty or missing name leaves the
      drive empty. }
    procedure Load(const APath: string);
    { Swap in the bytes of another file of the same size (a saved working
      copy of this disk), keeping the geometry Load found.  False, and
      nothing changed, when the file is missing or a different size. }
    function LoadContents(const APath: string): Boolean;
    { Write the image to APath (via APath.tmp, then a rename). }
    procedure SaveContents(const APath: string);
    { True if a disk is in the drive. }
    function Present: Boolean;
    function ReadBlocks(Lba, Count: LongWord): TByteArr;
    procedure WriteBlocks(Lba: LongWord; const Data: array of Byte);
  private
    FDefaultGeom: TGeometry;  { geometry to use when there is no sidecar file }
    { Read APath.geom, if there is one: four numbers, for cylinders, heads,
      sectors and bytes. }
    procedure ReadSidecar(const APath: string);
  end;

  { The controller. The guest fills in a command block in memory, sets its
    status byte to ARMED and writes to the doorbell port. The command is
    carried out at once, inside that write. }
  THardDiskController = class(TBusDevice, IViSource)
  public
    Hd, Floppy: TDrive;
    CbAddr: LongWord;  { address of the hard disk's command block }
    ViFlag: Boolean;  { a finished command wants an interrupt }
    CommandLog: array of TCmdLogEntry;  { every command so far }
    Cpu: TCore;  { for access to memory }
    constructor Create(const HdImage, FloppyImage: string);
    { Look at both command blocks and run whichever is armed. }
    procedure Doorbell;
    { IViSource }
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
    { Run one command block. }
    procedure Process(Cb: LongWord; Drive: TDrive; IsFloppy: Boolean);
    { Direct memory access, by physical address. }
    function RdAt(A: LongWord): Byte;
    procedure WrAt(A: LongWord; V: Byte);
  end;

implementation

uses
  SysUtils;

{ ------------------------------------------------------------- TDrive }

{ ANominalGeom gives the drive a geometry even without a sidecar file. }
constructor TDrive.Create(const APath: string; ANominalGeom: Boolean);
begin
  inherited Create;
  HasGeometry := ANominalGeom;
  Geometry.Cyl := GEOM_CYL;
  Geometry.Heads := GEOM_HEADS;
  Geometry.Spt := GEOM_SPT;
  Geometry.Bps := GEOM_BPS;
  FDefaultGeom := Geometry;
  Load(APath);
end;

procedure TDrive.Load(const APath: string);
var
  Fs: TFileStream;
  N: Int64;
begin
  ImagePath := APath;
  SetLength(Image, 0);
  Sectors := 0;
  Dirty := False;
  Geometry := FDefaultGeom;
  if (APath <> '') and FileExists(APath) then
  begin
    Fs := TFileStream.Create(APath, fmOpenRead);
    try
      N := Fs.Size;
      SetLength(Image, N);
      if N > 0 then
        Fs.ReadBuffer(Image[0], N);
    finally
      Fs.Free;
    end;
    Sectors := Length(Image) div 512;
    ReadSidecar(APath);
  end;
end;

procedure TDrive.ReadSidecar(const APath: string);
var
  Fs: TFileStream;
  S: string;
  Toks: array[0..7] of string;
  NTok, I, P, Code: Integer;
  Cur: string;
  V: array[0..3] of LongWord;
  Ok: Boolean;
begin
  if not FileExists(APath + '.geom') then
    Exit;
  Fs := TFileStream.Create(APath + '.geom', fmOpenRead);
  try
    SetLength(S, Fs.Size);
    if Fs.Size > 0 then
      Fs.ReadBuffer(S[1], Fs.Size);
  finally
    Fs.Free;
  end;
  { Split the file into words, by hand to match the reference's whitespace
    rules. }
  NTok := 0;
  P := 1;
  while (P <= Length(S)) and (NTok < 8) do
  begin
    while (P <= Length(S)) and (S[P] in [' ', #9, #10, #13]) do
      Inc(P);
    Cur := '';
    while (P <= Length(S)) and not (S[P] in [' ', #9, #10, #13]) do
    begin
      Cur := Cur + S[P];
      Inc(P);
    end;
    if Cur <> '' then
    begin
      Toks[NTok] := Cur;
      Inc(NTok);
    end;
  end;
  { Use it only if it holds exactly four positive numbers. }
  Ok := NTok = 4;
  if Ok then
    for I := 0 to 3 do
    begin
      Val(Toks[I], V[I], Code);
      if (Code <> 0) or (V[I] = 0) then
        Ok := False;
    end;
  if Ok then
  begin
    Geometry.Cyl := V[0];
    Geometry.Heads := V[1];
    Geometry.Spt := V[2];
    Geometry.Bps := V[3];
    HasGeometry := True;
  end;
end;

function TDrive.Present: Boolean;
begin
  Result := Length(Image) > 0;
end;

function TDrive.LoadContents(const APath: string): Boolean;
var
  Fs: TFileStream;
begin
  Result := False;
  if (Length(Image) = 0) or not FileExists(APath) then
    Exit;
  Fs := TFileStream.Create(APath, fmOpenRead);
  try
    { A copy of a different size is some other disk. }
    if Fs.Size <> Length(Image) then
      Exit;
    Fs.ReadBuffer(Image[0], Length(Image));
  finally
    Fs.Free;
  end;
  Dirty := False;
  Result := True;
end;

procedure TDrive.SaveContents(const APath: string);
var
  Fs: TFileStream;
begin
  { Write a temporary file first, so that a crash part way cannot damage
    the last good copy. }
  Fs := TFileStream.Create(APath + '.tmp', fmCreate);
  try
    if Length(Image) > 0 then
      Fs.WriteBuffer(Image[0], Length(Image));
  finally
    Fs.Free;
  end;
  if FileExists(APath) then
    DeleteFile(APath);
  if not RenameFile(APath + '.tmp', APath) then
    raise EInOutError.Create('cannot rename ' + APath + '.tmp');
  Dirty := False;
end;

{ Read Count blocks. Anything past the end of the image, or all of it if
  there is no disk, reads as zeros. }
function TDrive.ReadBlocks(Lba, Count: LongWord): TByteArr;
var
  N, Off, Avail, CopyN, I: LongWord;
begin
  N := Count * 512;
  SetLength(Result, N);
  for I := 0 to N - 1 do
    Result[I] := 0;
  if not Present then
    Exit;
  Off := Lba * 512;
  if Off >= LongWord(Length(Image)) then
    Exit;
  Avail := Length(Image) - Off;
  CopyN := N;
  if CopyN > Avail then
    CopyN := Avail;
  for I := 0 to CopyN - 1 do
    Result[I] := Image[Off + I];
end;

{ Write whole blocks. Whatever goes past the end of the image is dropped. }
procedure TDrive.WriteBlocks(Lba: LongWord; const Data: array of Byte);
var
  Off, EndAddr, CopyN, I: LongWord;
begin
  if not Present then
    Exit;
  Off := Lba * 512;
  if Off >= LongWord(Length(Image)) then
    Exit;
  EndAddr := Off + LongWord(Length(Data));
  if EndAddr > LongWord(Length(Image)) then
    EndAddr := Length(Image);
  CopyN := EndAddr - Off;
  if CopyN > 0 then
    Dirty := True;
  for I := 0 to CopyN - 1 do
    Image[Off + I] := Data[I];
end;

{ ------------------------------------------------- THardDiskController }

constructor THardDiskController.Create(const HdImage, FloppyImage: string);
begin
  inherited Create;
  Hd := TDrive.Create(HdImage, True);
  Floppy := TDrive.Create(FloppyImage, False);
  CbAddr := CB_DEFAULT;
  ViFlag := False;
  SetLength(CommandLog, 0);
  Cpu := nil;
end;

{ These go straight to the 8 MB array. The transfer does not pass through
  the MMU or the ROM and device regions, so DMA into video memory would not
  reach the card's buffer. }
function THardDiskController.RdAt(A: LongWord): Byte;
begin
  if Cpu <> nil then
    Result := Cpu.Mem^[A and $7FFFFF]
  else
    Result := 0;
end;

procedure THardDiskController.WrAt(A: LongWord; V: Byte);
begin
  if Cpu <> nil then
    Cpu.Mem^[A and $7FFFFF] := V and $FF;
end;

procedure THardDiskController.Doorbell;
begin
  Process(CbAddr, Hd, False);
  Process(CbAddr + FLOPPY_OFFSET, Floppy, True);
end;

procedure THardDiskController.Process(Cb: LongWord; Drive: TDrive;
  IsFloppy: Boolean);
var
  Opcode, Lunhi, Mid, Low, Bcnt: Byte;
  Dma, Lba, N, I: LongWord;
  Status: Byte;
  Data: TByteArr;
begin
  if Cpu = nil then
    Exit;
  if RdAt(Cb + $0C) <> ARMED then
    Exit;
  { The command block:
      0      opcode
      1-3    block number, 21 bits, high byte first
      4      block count (0 means 1 here)
      6-8    memory address, 24 bits, high byte first
      12     status, ARMED on entry
      13,14  copies of bytes 1 and 2, written on completion }
  Opcode := RdAt(Cb + $00);
  Lunhi := RdAt(Cb + $01);
  Mid := RdAt(Cb + $02);
  Low := RdAt(Cb + $03);
  Bcnt := RdAt(Cb + $04);
  Dma := (LongWord(RdAt(Cb + $06)) shl 16) or
         (LongWord(RdAt(Cb + $07)) shl 8) or RdAt(Cb + $08);
  Lba := (LongWord(Lunhi and $1F) shl 16) or (LongWord(Mid) shl 8) or Low;
  if Bcnt = 0 then
    N := 1
  else
    N := Bcnt;
  SetLength(CommandLog, Length(CommandLog) + 1);
  if IsFloppy then
    CommandLog[High(CommandLog)].Ctrl := 'fd'
  else
    CommandLog[High(CommandLog)].Ctrl := 'hd';
  CommandLog[High(CommandLog)].Opcode := Opcode;
  CommandLog[High(CommandLog)].Lba := Lba;
  CommandLog[High(CommandLog)].N := N;
  CommandLog[High(CommandLog)].Dma := Dma;
  case Opcode of
    { Commands with nothing to do on an image, such as "test ready"; they
      only need a disk to be there. }
    $00, $01, $03, $05, $0C:
      if Drive.Present then
        Status := ST_OK
      else
        Status := ST_NOT_READY;
    { Format: accepted, but the image is not touched. }
    $04:
      if Drive.Present then
        Status := ST_DONE
      else
        Status := ST_NOT_READY;
    { Set the address of the command blocks. Only the hard disk's block can
      do this. }
    $0F:
      begin
        if not IsFloppy then
          CbAddr := Dma;
        Status := ST_OK;
      end;
    { Read blocks from disk to memory. }
    $08:
      begin
        if (not Drive.Present) or (Lba + N > Drive.Sectors) then
          Status := ST_NOT_READY
        else
        begin
          Data := Drive.ReadBlocks(Lba, N);
          for I := 0 to High(Data) do
            WrAt(Dma + I, Data[I]);
          Status := ST_DONE;
        end;
      end;
    { Write blocks from memory to disk. }
    $0A:
      begin
        if (not Drive.Present) or (Lba + N > Drive.Sectors) then
          Status := ST_NOT_READY
        else
        begin
          SetLength(Data, N * 512);
          for I := 0 to N * 512 - 1 do
            Data[I] := RdAt(Dma + I);
          Drive.WriteBlocks(Lba, Data);
          Status := ST_DONE;
        end;
      end;
  else
    Status := ST_BAD_OPCODE;
  end;
  { Report completion. Writing the status over ARMED also keeps the command
    from running twice. }
  WrAt(Cb + $0C, Status);
  WrAt(Cb + $0D, Lunhi);
  WrAt(Cb + $0E, Mid);
  ViFlag := True;
end;

{ Interrupt sources this device does not have. }
function THardDiskController.PaInterrupt: Integer;
begin
  Result := -1;
end;

function THardDiskController.Ct3Interrupt: Integer;
begin
  Result := -1;
end;

function THardDiskController.RxbInt: Boolean;
begin
  Result := False;
end;

function THardDiskController.SccVector: Integer;
begin
  Result := -1;
end;

{ The completion interrupt. The board clears it once the CPU has taken it. }
function THardDiskController.ViPending: Boolean;
begin
  Result := ViFlag;
end;

function THardDiskController.NeedsTick: Boolean;
begin
  Result := False;
end;

function THardDiskController.Pending: Boolean;
begin
  Result := ViFlag;
end;

procedure THardDiskController.ClearVi;
begin
  ViFlag := False;
end;

procedure THardDiskController.Tick;
begin
end;



function THardDiskController.RangeLo: LongWord;
begin
  Result := PDMAC_PORT;
end;

function THardDiskController.RangeHi: LongWord;
begin
  Result := PDMAC_PORT_HI;
end;

{ The doorbell cannot be read back. }
function THardDiskController.Read(Mode, Addr: LongWord): Byte;
begin
  Result := 0;
end;

procedure THardDiskController.Write(Mode, Addr: LongWord; Value: Byte);
begin
  { A write of 0 is ignored; any other value rings the bell. }
  if ((Addr and $0FFF) >= PDMAC_PORT) and ((Addr and $0FFF) <= PDMAC_PORT_HI) and
     (Value <> 0) then
    Doorbell;
end;

end.

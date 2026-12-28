{$mode objfpc}{$H+}{$B+}
unit test_pdmac;

{ PDMAC disk card suite (ports tests/test_storage_pdmac.py): shared
  doorbell, armed-block convention, SASI command block, completion
  statuses + echo, floppy block at cb+0x10, ChangeCmdBlockAddr,
  LBA-flat container, geometry sidecar, Bcnt=0 single-block and
  read-range boundary edges. 45 checks + 2 ROM-gated skips
  fresh-clone (61 with ROMs).
}

interface

function RunPdmac: Integer;

implementation

uses
  SysUtils, Classes, C900P.Cpu.K, C900P.Cpu, C900P.Bus, C900P.Board,
  C900P.Machine, C900P.Hdc, C900P.Scc, C900P.Cio, z8001_kit;

{ A disk card with drives made of zeros in memory, so the tests need no
  image files. A size of 0 means "no disk in this drive". }
procedure MakeCard(out Card: THardDiskController; out C: TCore;
  HdBytes, FdBytes: LongWord);
var
  I: LongWord;
begin
  Card := THardDiskController.Create('', '');
  C := TCore.Create;
  Card.Cpu := C;
  if HdBytes > 0 then
  begin
    SetLength(Card.Hd.Image, HdBytes);
    for I := 0 to HdBytes - 1 do
      Card.Hd.Image[I] := 0;
    Card.Hd.Sectors := HdBytes div 512;
  end;
  if FdBytes > 0 then
  begin
    SetLength(Card.Floppy.Image, FdBytes);
    for I := 0 to FdBytes - 1 do
      Card.Floppy.Image[I] := 0;
    Card.Floppy.Sectors := FdBytes div 512;
  end;
end;

{ Fills in a command block at Base, in the form the ROM and the kernel use:
  opcode, 21-bit block number, block count and the 24-bit memory address.
  The last byte marks the block as armed; the card overwrites it with the
  status. }
procedure Arm(C: TCore; Base, Opcode, Lba: LongWord; Bcnt: Byte;
  Dma: LongWord);
var
  I: Integer;
begin
  for I := 0 to 15 do
    C.Mem^[Base + I] := 0;
  C.Mem^[Base + $00] := Opcode;
  C.Mem^[Base + $01] := (Lba shr 16) and $1F;
  C.Mem^[Base + $02] := (Lba shr 8) and $FF;
  C.Mem^[Base + $03] := Lba and $FF;
  C.Mem^[Base + $04] := Bcnt;
  C.Mem^[Base + $06] := (Dma shr 16) and $FF;
  C.Mem^[Base + $07] := (Dma shr 8) and $FF;
  C.Mem^[Base + $08] := Dma and $FF;
  C.Mem^[Base + $0C] := ARMED;
end;

{ The disk size of the original drive. }
procedure TestGeometryPin;
begin
  Check('geometry 612 cylinders', GEOM_CYL = 612, '');
  Check('geometry 4 heads', GEOM_HEADS = 4, '');
  Check('geometry 17 sectors/track', GEOM_SPT = 17, '');
  Check('geometry 512-byte sectors', GEOM_BPS = 512, '');
  Check('geometry products to his hdd.bin size',
    GEOM_CYL * GEOM_HEADS * GEOM_SPT * GEOM_BPS = 21307392,
    IntToStr(GEOM_CYL * GEOM_HEADS * GEOM_SPT * GEOM_BPS));
end;

{ One port write (the "doorbell") starts the card. It looks at both blocks,
  hard disk and floppy, and serves only those that are armed. }
procedure TestArmedConvention;
var
  Card: THardDiskController;
  C: TCore;
  N: Integer;
begin
  MakeCard(Card, C, 2048, 0);
  Arm(C, CB_DEFAULT, $00, 0, 1, $080400);
  C.Mem^[CB_DEFAULT + $0C] := $00;
  Arm(C, CB_DEFAULT + FLOPPY_OFFSET, $00, 0, 1, $080400);
  Card.Write(0, PDMAC_PORT, 1);
  Check('unarmed hd block left alone', C.Mem^[CB_DEFAULT + $0C] = $00, '');
  Check('armed floppy block completed',
    C.Mem^[CB_DEFAULT + FLOPPY_OFFSET + $0C] = ST_NOT_READY, '');
  Check('doorbell logged the floppy command only',
    (Length(Card.CommandLog) = 1) and (Card.CommandLog[0].Ctrl = 'fd'), '');
  N := Length(Card.CommandLog);
  Card.Write(0, PDMAC_PORT, 0);
  Check('doorbell write 0 does not ring', Length(Card.CommandLog) = N, '');
  C.Free;
end;

{ Each command with its status byte: 00 = ok, 80 = finished, 81 = bad
  command, 92 = not ready or outside the disk. }
procedure TestStatuses;
var
  Card: THardDiskController;
  C, C2: TCore;
  Card2: THardDiskController;
  I: LongWord;
  Ok: Boolean;
begin
  MakeCard(Card, C, 2048, 0);
  for I := 0 to 2047 do
    Card.Hd.Image[I] := (I * 11 + 5) and $FF;  { a pattern that shows shifted data }
  Arm(C, CB_DEFAULT, $00, 0, 1, $080400);
  Card.Write(0, PDMAC_PORT, 1);
  Check('TestDriveReady present -> 0x00', C.Mem^[CB_DEFAULT + $0C] = ST_OK,
    Hex8(C.Mem^[CB_DEFAULT + $0C]));
  Arm(C, CB_DEFAULT, $08, 2, 2, $090000);  { 08 = read: block 2, two blocks }
  Card.Write(0, PDMAC_PORT, 1);
  Check('Read completes 0x80', C.Mem^[CB_DEFAULT + $0C] = ST_DONE,
    Hex8(C.Mem^[CB_DEFAULT + $0C]));
  Ok := True;
  for I := 0 to 1023 do
    if C.Mem^[$090000 + I] <> Card.Hd.Image[1024 + I] then
      Ok := False;
  Check('Read data lands verbatim (lba 2, 2 blocks)', Ok, '');
  Arm(C, CB_DEFAULT, $08, 4, 1, $090000);  { block 4 is past the end of a 4-block disk }
  Card.Write(0, PDMAC_PORT, 1);
  Check('Read out of range -> 0x92',
    C.Mem^[CB_DEFAULT + $0C] = ST_NOT_READY,
    Hex8(C.Mem^[CB_DEFAULT + $0C]));
  for I := 0 to 511 do
    C.Mem^[$090000 + I] := ($AA xor I) and $FF;
  Arm(C, CB_DEFAULT, $0A, 1, 1, $090000);  { 0A = write }
  Card.Write(0, PDMAC_PORT, 1);
  Check('Write completes 0x80', C.Mem^[CB_DEFAULT + $0C] = ST_DONE, '');
  Ok := True;
  for I := 0 to 511 do
    if Card.Hd.Image[512 + I] <> (($AA xor I) and $FF) then
      Ok := False;
  Check('Write round-trips to the image', Ok, '');
  Arm(C, CB_DEFAULT, $77, 0, 1, $080400);  { 77 is no command }
  Card.Write(0, PDMAC_PORT, 1);
  Check('bad opcode -> 0x81', C.Mem^[CB_DEFAULT + $0C] = ST_BAD_OPCODE, '');
  { A second card without any disk. }
  MakeCard(Card2, C2, 0, 0);
  Arm(C2, CB_DEFAULT, $00, 0, 1, $080400);
  Card2.Write(0, PDMAC_PORT, 1);
  Check('no image TestDriveReady -> 0x92',
    C2.Mem^[CB_DEFAULT + $0C] = ST_NOT_READY, '');
  Arm(C2, CB_DEFAULT, $08, 0, 1, $080400);
  Card2.Write(0, PDMAC_PORT, 1);
  Check('no image Read -> 0x92', C2.Mem^[CB_DEFAULT + $0C] = ST_NOT_READY,
    '');
  { The card copies two bytes of the block number next to the status, so
    the driver can match the answer to its command. }
  Arm(C, CB_DEFAULT, $00, $020304, 1, $080400);
  C.Mem^[CB_DEFAULT + $01] := $12;
  C.Mem^[CB_DEFAULT + $02] := $34;
  Card.Write(0, PDMAC_PORT, 1);
  Check('completion echoes lunhi at +0x0D', C.Mem^[CB_DEFAULT + $0D] = $12,
    Hex8(C.Mem^[CB_DEFAULT + $0D]));
  Check('completion echoes mid at +0x0E', C.Mem^[CB_DEFAULT + $0E] = $34,
    Hex8(C.Mem^[CB_DEFAULT + $0E]));
  C2.Free;
  C.Free;
end;

{ The doorbell answers on a whole range of ports. }
procedure TestPortRange;
var
  Card: THardDiskController;
  C: TCore;
begin
  MakeCard(Card, C, 512, 0);
  Arm(C, CB_DEFAULT, $00, 0, 1, $080400);
  Card.Write(0, $0577, 1);
  Check('write to 0x0577 rings the doorbell',
    C.Mem^[CB_DEFAULT + $0C] = ST_OK, Hex8(C.Mem^[CB_DEFAULT + $0C]));
  Check('PDMAC port reads return 0', Card.Read(0, $0500) = 0, '');
  C.Free;
end;

{ The floppy has its own command block, 16 bytes after the one of the hard
  disk. }
procedure TestFloppyBlock;
var
  Card: THardDiskController;
  C: TCore;
  I: LongWord;
  Ok: Boolean;
begin
  MakeCard(Card, C, 0, 512);
  for I := 0 to 511 do
    Card.Floppy.Image[I] := (I * 3 + 1) and $FF;
  Arm(C, CB_DEFAULT + FLOPPY_OFFSET, $08, 0, 1, $090000);
  Card.Write(0, PDMAC_PORT, 1);
  Check('floppy Read completes 0x80',
    C.Mem^[CB_DEFAULT + FLOPPY_OFFSET + $0C] = ST_DONE, '');
  Ok := True;
  for I := 0 to 511 do
    if C.Mem^[$090000 + I] <> Card.Floppy.Image[I] then
      Ok := False;
  Check('floppy data lands verbatim', Ok, '');
  Arm(C, CB_DEFAULT + FLOPPY_OFFSET, $04, 0, 1, $080400);
  Card.Write(0, PDMAC_PORT, 1);
  Check('floppy FormatDisk -> 0x80',
    C.Mem^[CB_DEFAULT + FLOPPY_OFFSET + $0C] = ST_DONE, '');
  C.Free;
end;

{ Command 0F moves the command blocks to another address. The kernel does
  this when it takes over from the ROM. }
procedure TestChangeCmdBlk;
var
  Card: THardDiskController;
  C: TCore;
begin
  MakeCard(Card, C, 512, 0);
  Arm(C, CB_DEFAULT, $0F, 0, 0, $0A0000);
  Card.Write(0, PDMAC_PORT, 1);
  Check('ChangeCmdBlockAddr completes 0x00',
    C.Mem^[CB_DEFAULT + $0C] = ST_OK, Hex8(C.Mem^[CB_DEFAULT + $0C]));
  Check('command block moved', Card.CbAddr = $0A0000,
    IntToHex(Card.CbAddr, 6));
  Arm(C, $0A0000, $00, 0, 1, $080400);
  Card.Write(0, PDMAC_PORT, 1);
  Check('new block is serviced', C.Mem^[$0A0000 + $0C] = ST_OK, '');
  C.Free;
end;

{ Every completed command raises the interrupt request. }
procedure TestViFlag;
var
  Card: THardDiskController;
  C: TCore;
begin
  MakeCard(Card, C, 512, 0);
  Check('vi_pending starts clear', not Card.ViFlag, '');
  Arm(C, CB_DEFAULT, $00, 0, 1, $080400);
  Card.Write(0, PDMAC_PORT, 1);
  Check('completion sets vi_pending', Card.ViFlag, '');
  C.Free;
end;

{ The class that holds a disk image: no file, a small file, and a read that
  runs past the end. }
procedure TestDriveContainer;
var
  D, D2: TDrive;
  Fs: TFileStream;
  I: LongWord;
  Ok: Boolean;
  Path: string;
  Buf: TByteArr;
begin
  D := TDrive.Create('', False);
  Check('absent image not present', not D.Present, '');
  Path := 'c900p_drive_test.tmp';
  Fs := TFileStream.Create(Path, fmCreate);
  try
    SetLength(Buf, 1024);
    for I := 0 to 1023 do
      Buf[I] := 0;
    Fs.WriteBuffer(Buf[0], 1024);
  finally
    Fs.Free;
  end;
  try
    D2 := TDrive.Create(Path, True);
    Check('image loads', D2.Present and (D2.Sectors = 2), '');
    Buf := D2.ReadBlocks(1, 2);
    Ok := (Length(Buf) = 1024);
    for I := 512 to 1023 do
      if Buf[I] <> 0 then
        Ok := False;
    Check('read past image zero-fills', Ok, '');
    D2.Free;
  finally
    DeleteFile(Path);
  end;
  D.Free;
end;

{ An image can have a small text file beside it, name.geom, with cylinders,
  heads, sectors and bytes per sector. Anything unreadable in it gives the
  default geometry. }
procedure TestContainerSidecar;
var
  D: TDrive;
  Fs: TFileStream;
  Path: string;
  Buf: TByteArr;
  I: LongWord;
  Ok: Boolean;
begin
  Path := 'c900p_geom_test.tmp';
  Fs := TFileStream.Create(Path, fmCreate);
  try
    SetLength(Buf, 1024);
    for I := 0 to 1023 do
      Buf[I] := 0;
    Fs.WriteBuffer(Buf[0], 1024);
  finally
    Fs.Free;
  end;
  try
    D := TDrive.Create(Path, True);
    Check('default geometry is Pleban''s 612x4x17x512',
      (D.Geometry.Cyl = 612) and (D.Geometry.Heads = 4) and
      (D.Geometry.Spt = 17) and (D.Geometry.Bps = 512), '');
    Check('floppy default has no nominal geometry',
      not TDrive.Create(Path, False).HasGeometry, '');
    Fs := TFileStream.Create(Path + '.geom', fmCreate);
    try
      Fs.WriteBuffer('80 5 17 512'#10[1], 12);
    finally
      Fs.Free;
    end;
    D.Load(Path);
    Check('sidecar geometry loads',
      (D.Geometry.Cyl = 80) and (D.Geometry.Heads = 5) and
      (D.Geometry.Spt = 17) and (D.Geometry.Bps = 512), '');
    Fs := TFileStream.Create(Path + '.geom', fmCreate);
    try
      Fs.WriteBuffer('garbage'[1], 7);
    finally
      Fs.Free;
    end;
    D.Load(Path);
    Check('malformed sidecar falls back to default', D.Geometry.Cyl = 612,
      IntToStr(D.Geometry.Cyl));
    Fs := TFileStream.Create(Path + '.geom', fmCreate);
    try
      Fs.WriteBuffer('80 5 17'[1], 7);
    finally
      Fs.Free;
    end;
    D.Load(Path);
    Check('partial sidecar falls back to default', D.Geometry.Cyl = 612, '');
    DeleteFile(Path + '.geom');
    D.Load(Path);
    Check('geometry sidecar removed -> default again',
      D.Geometry.Cyl = 612, '');
    Buf := D.ReadBlocks(1, 1);
    Ok := Length(Buf) = 512;
    for I := 0 to 511 do
      if Buf[I] <> 0 then
        Ok := False;
    Check('addressing stays LBA-flat with any geometry', Ok, '');
    D.Free;
  finally
    if FileExists(Path + '.geom') then
      DeleteFile(Path + '.geom');
    if FileExists(Path) then
      DeleteFile(Path);
  end;
end;

{ The real ROM boots from a disk made here, whose boot block is only a
  pattern. That checks the whole path from the ROM through the card into
  memory. }
procedure TestBootBlockGate;
var
  C: TCore;
  B: TBoard;
  Hdc: THardDiskController;
  Kbd: TZ8036CIO;
  Fs: TFileStream;
  Img: array of Byte;
  Path: string;
  Pattern: array[0..511] of Byte;
  I: Integer;
  Steps, Injected, HdRead: LongWord;
  Log: array of TCmdLogEntry;
  FirstOk, Has0C, ReadOk, DoneOk, DataOk: Boolean;
begin
  if not HaveRoms then
  begin
    Skip('boot-block gate');
    Exit;
  end;
  Path := 'c900p_bootblock.tmp';
  SetLength(Img, 16 * 512);
  for I := 0 to 16 * 512 - 1 do
    Img[I] := 0;
  for I := 0 to 511 do
  begin
    Pattern[I] := (I * 7 + 3) and $FF;
    Img[2 * 512 + I] := Pattern[I];
  end;
  Fs := TFileStream.Create(Path, fmCreate);
  try
    Fs.WriteBuffer(Img[0], Length(Img));
  finally
    Fs.Free;
  end;
  try
    { Run until the boot block has arrived. }
    MakeMachine('server', C, B, Path, '', RomLoPath, RomHiPath, 1024);
    Hdc := THardDiskController(B.Hdc);
    Kbd := TZ8036CIO(B.Keyboard);
    Check('card carries the synthetic image', B <> nil, '');
    Check('hard disk present', Hdc.Hd.Present, '');
    Check('no floppy attached (as shipped)', not Hdc.Floppy.Present, '');
    Steps := 0;
    Injected := 0;
    HdRead := $FFFFFFFF;
    while Steps < 22000000 do
    begin
      Inc(Steps);
      B.Step;
      { The PC is in the ROM's wait-for-a-key loop: press Return (scan code
        1C) to start the boot. }
      if ((C.Pc = $107A) or (C.Pc = $107C) or (C.Pc = $107E)) and
         (Steps > 5000000) and (Injected < 2) then
      begin
        Kbd.Press(#$1C);
        Inc(Injected);
      end;
      Log := Hdc.CommandLog;
      for I := 0 to High(Log) do
        if (Log[I].Ctrl = 'hd') and (Log[I].Opcode = $08) then
          HdRead := I;
      if (HdRead <> $FFFFFFFF) and (C.Mem^[CB_DEFAULT + $0C] = ST_DONE) then
        Break;
    end;
    Log := Hdc.CommandLog;
    { {$B+} evaluates every operand: guard before indexing }
    FirstOk := False;
    if Length(Log) >= 1 then
      FirstOk := (Log[0].Ctrl = 'fd') and
        (Log[0].Opcode = $08) and (Log[0].Lba = 2) and (Log[0].N = 1) and
        (Log[0].Dma = $080400);
    Check('floppy READ lba 2 attempted first', FirstOk, '');
    Has0C := False;
    for I := 0 to High(Log) do
      if (Log[I].Ctrl = 'hd') and (Log[I].Opcode = $0C) then
        Has0C := True;
    Check('hard-disk 0x0C command issued', Has0C, '');
    ReadOk := False;
    if HdRead < LongWord(Length(Log)) then
      ReadOk := (Log[HdRead].Ctrl = 'hd') and
        (Log[HdRead].Opcode = $08) and (Log[HdRead].Lba = 2) and
        (Log[HdRead].N = 1) and (Log[HdRead].Dma = $080400);
    Check('hard-disk boot READ lba 2 issued', ReadOk, '');
    DoneOk := C.Mem^[CB_DEFAULT + $0C] = ST_DONE;
    Check('boot READ completes 0x80', DoneOk, Hex8(C.Mem^[CB_DEFAULT + $0C]));
    DataOk := True;
    for I := 0 to 511 do
      if C.Mem^[$080400 + I] <> Pattern[I] then
        DataOk := False;
    Check('boot block lands at 0x080400 verbatim', DataOk, '');
    C.Free;
  finally
    if FileExists(Path) then
      DeleteFile(Path);
  end;
end;

{ Counts how often Sub occurs in S. }
function CountSub(const S, Sub: string): LongWord;
var
  I: LongWord;
begin
  Result := 0;
  I := 1;
  while I + Length(Sub) - 1 <= Length(S) do
  begin
    if Copy(S, I, Length(Sub)) = Sub then
      Inc(Result);
    Inc(I);
  end;
end;

{ Types a line on the serial port. False when the guest did not take a
  character in time. }
function SendLine(Scc: TSccConsole; B: TBoard; const Line: string): Boolean;
var
  Ch: Char;
  N: LongWord;
begin
  Result := True;
  for Ch in Line do
  begin
    Scc.Send(Ch);
    N := 0;
    while Scc.Ch[CH_B].RxAvail and (N < 1500000) do
    begin
      Inc(N);
      B.Step;
    end;
    if Scc.Ch[CH_B].RxAvail then
      Result := False;
    { Give the guest time to echo the character before the next one. }
    N := 0;
    while N < 200000 do
    begin
      Inc(N);
      B.Step;
    end;
  end;
end;

{ A complete session: boot, log in over the serial line, mount the hard
  disk and list it. The command log of the card shows that the disk was
  really read. }
procedure TestFullMachineGate;
var
  C: TCore;
  B: TBoard;
  Hdc: THardDiskController;
  Scc: TSccConsole;
  I, Mark: Integer;
  N, Before: LongWord;
  LoginOk, Ok: Boolean;
  Tail, Text: string;
  Banners: LongWord;
  MountOk, LsCmd, LsOk, ListingOk, PromptOk: Boolean;
  LsHd: array of TCmdLogEntry;
  E: TCmdLogEntry;
begin
  if not (HaveRoms and FileExists(ImageLoRes)) then
  begin
    Skip('full-machine 7b gate (Low.Res image absent)');
    Exit;
  end;
  MakeMachine('server', C, B, ImageLoRes, ImageLoRes, RomLoPath, RomHiPath,
    1024);
  Hdc := THardDiskController(B.Hdc);
  Scc := TSccConsole(B.SccConsole);

  { run until pred or cap; settle(n) just burns n steps }
  N := 0;
  while N < 24000000 do
  begin
    Inc(N);
    B.Step;
    if (N mod 100000 = 0) and (Pos('Coherent login:', Scc.Text) > 0) then
      Break;
  end;
  Check('server config reaches the multi-user login banner',
    Pos('Coherent login:', Scc.Text) > 0, '');
  Mark := 0;
  for E in Hdc.CommandLog do
    if E.Ctrl = 'hd' then
      Inc(Mark);
  Check('boot-phase hd commands flowed through the card', Mark >= 1,
    IntToStr(Length(Hdc.CommandLog)));

  { Try up to three times, because the login prompt can appear again while
    a character is under way. }
  LoginOk := False;
  for I := 1 to 3 do
  begin
    Banners := CountSub(Scc.Text, 'Coherent login:');
    N := 0;
    while N < 2000000 do
    begin
      Inc(N);
      B.Step;
    end;
    if CountSub(Scc.Text, 'Coherent login:') <> Banners then
      Continue;
    SendLine(Scc, B, 'root' + #10);
    N := 0;
    while N < 8000000 do
    begin
      Inc(N);
      B.Step;
      Text := Scc.Text;
      if (Length(Text) > 0) and (Text[Length(Text)] = '#') then
      begin
        LoginOk := True;
        Break;
      end;
    end;
    if LoginOk then
      Break;
  end;
  Check('serial login on tty50 reaches the shell', LoginOk,
    Copy(Scc.Text, Length(Scc.Text) - 119, 120));

  { Mounting must read block 1, the superblock of the file system. }
  Mark := Length(Hdc.CommandLog);
  Ok := SendLine(Scc, B, 'mkdir /hd' + #10);
  Ok := SendLine(Scc, B, 'mount /dev/hd0 /hd' + #10) and Ok;
  N := 0;
  while N < 1500000 do
  begin
    Inc(N);
    B.Step;
  end;
  MountOk := False;
  for I := Mark to High(Hdc.CommandLog) do
    if (Hdc.CommandLog[I].Ctrl = 'hd') and
       (Hdc.CommandLog[I].Opcode = $08) and (Hdc.CommandLog[I].Lba = 1) then
      MountOk := True;
  Check('mount /dev/hd0 reads the superblock via the hd path',
    Ok and MountOk, '');

  { Listing the root directory must read block 2, where the inodes start,
    and more. }
  Before := Length(Scc.Output);
  Mark := Length(Hdc.CommandLog);
  LsCmd := SendLine(Scc, B, 'ls /hd' + #10);
  Check('ls /hd sends a command', LsCmd, '');
  N := 0;
  while N < 1500000 do
  begin
    Inc(N);
    B.Step;
  end;
  Tail := Copy(Scc.Text, Before + 1, Length(Scc.Output) - Before);
  SetLength(LsHd, 0);
  for I := Mark to High(Hdc.CommandLog) do
    if (Hdc.CommandLog[I].Ctrl = 'hd') and
       (Hdc.CommandLog[I].Opcode = $08) then
    begin
      SetLength(LsHd, Length(LsHd) + 1);
      LsHd[High(LsHd)] := Hdc.CommandLog[I];
    end;
  LsOk := (Length(LsHd) >= 2);
  if LsOk then
  begin
    LsOk := False;
    for E in LsHd do
      if E.Lba = 2 then
        LsOk := True;
  end;
  Check('ls /hd reads the hd filesystem (lba 2 + more)', LsOk, '');
  ListingOk := (Pos('coherent', Tail) > 0) and (Pos('bin', Tail) > 0);
  Check('hd root listing appears on the serial terminal', ListingOk,
    Copy(Tail, 1, 120));
  { Remove blanks at the end, then look for the prompt. }
  while (Length(Tail) > 0) and
        (Tail[Length(Tail)] in [#9, #10, #13, ' ']) do
    Delete(Tail, Length(Tail), 1);
  PromptOk := (Length(Tail) > 0) and (Tail[Length(Tail)] = '#');
  Check('shell prompt returns', PromptOk, Copy(Tail, 1, 40));
  C.Free;
end;

{ Block count 0 counts as 1. }
procedure TestBlockCountZeroMeansOne;
var
  Card: THardDiskController;
  C: TCore;
  I: LongWord;
  Ok: Boolean;
begin
  MakeCard(Card, C, 2048, 0);
  for I := 0 to 2047 do
    Card.Hd.Image[I] := (I * 7 + 3) and $FF;
  Arm(C, CB_DEFAULT, $08, 1, 0, $090000);
  Card.Write(0, PDMAC_PORT, 1);
  Check('Bcnt=0 reads a single block', C.Mem^[CB_DEFAULT + $0C] = ST_DONE,
    Hex8(C.Mem^[CB_DEFAULT + $0C]));
  Ok := True;
  for I := 0 to 511 do
    if C.Mem^[$090000 + I] <> Card.Hd.Image[512 + I] then
      Ok := False;
  Check('Bcnt=0 data lands verbatim (512 bytes)', Ok, '');
  C.Free;
end;

{ A read that ends exactly at the end of the disk is legal. One that goes
  past it must fail and leave memory alone. }
procedure TestReadRangeBoundary;
var
  Card: THardDiskController;
  C: TCore;
  I: LongWord;
begin
  MakeCard(Card, C, 2048, 0);
  Arm(C, CB_DEFAULT, $08, 3, 1, $090000);
  Card.Write(0, PDMAC_PORT, 1);
  Check('exact-fit read (lba 3 of 4 sectors) completes',
    C.Mem^[CB_DEFAULT + $0C] = ST_DONE, Hex8(C.Mem^[CB_DEFAULT + $0C]));
  for I := 0 to 511 do
    C.Mem^[$090000 + I] := $5A;
  Arm(C, CB_DEFAULT, $08, 3, 2, $090000);
  Card.Write(0, PDMAC_PORT, 1);
  Check('overlapping read fails 0x92',
    C.Mem^[CB_DEFAULT + $0C] = ST_NOT_READY,
    Hex8(C.Mem^[CB_DEFAULT + $0C]));
  Check('failed read leaves the DMA buffer untouched',
    C.Mem^[$090000] = $5A, Hex8(C.Mem^[$090000]));
  C.Free;
end;

function RunPdmac: Integer;
begin
  ResetCounts;
  TestGeometryPin;
  TestArmedConvention;
  TestStatuses;
  TestPortRange;
  TestFloppyBlock;
  TestChangeCmdBlk;
  TestViFlag;
  TestDriveContainer;
  TestContainerSidecar;
  TestBootBlockGate;
  TestFullMachineGate;
  TestBlockCountZeroMeansOne;
  TestReadRangeBoundary;
  Result := Summary('pdmac');
end;

end.

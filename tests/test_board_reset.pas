{$mode objfpc}{$H+}{$B+}
unit test_board_reset;

{ Board reset / memory-map suite (ports tests/test_board_reset.py):
  interleave_boot_roms anchors, Board.reset ROM window + presence
  model + ram_kb validation, synthetic-ROM boot, and the real-ROM
  execution gate.  ROM-dependent checks skip when the boot EPROM
  dumps are absent from assets/roms/ (not committed to the repo).
  34 checks with ROMs present; 19 pass + 4 skip without.
}

interface

function RunBoardReset: Integer;

implementation

uses
  SysUtils, Classes, C900P.Cpu.K, C900P.Cpu, C900P.Bus, C900P.Board,
  C900P.Mmu, C900P.Loader, z8001_kit;

{ A bare CPU and board, without devices or MMUs. This Fresh hides the one
  in z8001_kit. }
procedure Fresh(out C: TCore; out B: TBoard);
begin
  C := TCore.Create;
  B := TBoard.Create(C, TBus.Create);
end;

{ Puts one big-endian word into a ROM image. }
procedure ImgWord(var Img: array of Byte; Addr: LongWord; W: Word);
begin
  Img[Addr] := (W shr 8) and $FF;
  Img[Addr + 1] := W and $FF;
end;

{ The boot ROM comes as two chips, one for each half of the 16-bit bus. The
  loader weaves them together: even addresses from the H chip, odd ones
  from the L chip. }
procedure TestInterleave;
const
  { Addresses and words taken from the real ROM. They are spread over the
    image, so a wrong byte order or a wrong offset cannot pass. }
  AncAddr: array[0..5] of LongWord =
    ($0326, $01FE, $034A, $0CCC, $0D1C, $422C);
  AncWord: array[0..5] of Word =
    ($ABF1, $5F00, $0273, $2102, $CA3A, $8D08);
var
  Img, Buf: array of Byte;
  I: Integer;
  Got: Word;
  Raised: Boolean;
  Fs: TFileStream;
  LoTrunc, HiFull: string;
begin
  if not HaveRoms then
  begin
    Skip('interleave anchors');
    Exit;
  end;
  InterleaveBootRoms(RomLoPath, RomHiPath, Img);
  Check('image is the full 0x8000 ROM window', Length(Img) = $8000,
    IntToHex(Length(Img), 8));
  { the anchors are Commodore EPROM words: they only apply to that pair
    (another ROM in the slots, e.g. the synthetic one, skips them) }
  if HaveRealRoms then
    for I := 0 to 5 do
    begin
      Got := (Word(Img[AncAddr[I]]) shl 8) or Img[AncAddr[I] + 1];
      Check('interleave anchor ' + IntToHex(AncAddr[I], 4), Got = AncWord[I],
        IntToHex(Got, 4) + ' != ' + IntToHex(AncWord[I], 4));
    end
  else
    Skip('interleave anchors (ROM slots hold a non-Commodore image)');
  { Make a low chip that is one byte too short and a complete high chip.
    The loader must refuse to combine them. }
  LoTrunc := 'c900p_lo_trunc.tmp';
  HiFull := 'c900p_hi_full.tmp';
  try
    SetLength(Buf, $4000);
    Fs := TFileStream.Create(RomLoPath, fmOpenRead);
    try
      Fs.ReadBuffer(Buf[0], $4000);
    finally
      Fs.Free;
    end;
    SetLength(Buf, $3FFF);
    Fs := TFileStream.Create(LoTrunc, fmCreate);
    try
      Fs.WriteBuffer(Buf[0], $3FFF);
    finally
      Fs.Free;
    end;
    SetLength(Buf, $4000);
    Fs := TFileStream.Create(RomHiPath, fmOpenRead);
    try
      Fs.ReadBuffer(Buf[0], $4000);
    finally
      Fs.Free;
    end;
    Fs := TFileStream.Create(HiFull, fmCreate);
    try
      Fs.WriteBuffer(Buf[0], $4000);
    finally
      Fs.Free;
    end;
    Raised := False;
    try
      InterleaveBootRoms(LoTrunc, HiFull, Img);
    except
      on E: EMachineError do Raised := True;
    end;
    Check('mismatched pair rejected', Raised, 'accepted');
  finally
    if FileExists(LoTrunc) then
      DeleteFile(LoTrunc);
    if FileExists(HiFull) then
      DeleteFile(HiFull);
  end;
end;

{ Two more bad inputs: a file that does not exist, and two files of equal
  but wrong size (4 KB instead of 16 KB). }
procedure TestInterleaveEdges;
var
  Img: array of Byte;
  Raised: Boolean;
  Fs: TFileStream;
  Buf: array of Byte;
  I: Integer;
  SmallA, SmallB: string;
begin
  if not HaveRoms then
  begin
    Skip('interleave edge: missing EPROM');
    Skip('interleave edge: wrong-size pair');
    Exit;
  end;
  Raised := False;
  try
    InterleaveBootRoms('c900p_no_such_lo.bin', RomHiPath, Img);
  except
    on E: EMachineError do Raised := True;
  end;
  Check('missing EPROM file raises', Raised, 'accepted');
  SetLength(Buf, $1000);
  for I := 0 to $FFF do
    Buf[I] := 0;
  SmallA := 'c900p_small_a.tmp';
  SmallB := 'c900p_small_b.tmp';
  try
    Fs := TFileStream.Create(SmallA, fmCreate);
    try
      Fs.WriteBuffer(Buf[0], $1000);
    finally
      Fs.Free;
    end;
    Fs := TFileStream.Create(SmallB, fmCreate);
    try
      Fs.WriteBuffer(Buf[0], $1000);
    finally
      Fs.Free;
    end;
    Raised := False;
    try
      InterleaveBootRoms(SmallA, SmallB, Img);
    except
      on E: EMachineError do Raised := True;
    end;
    Check('equal-size pair that is not the 0x8000 window rejected', Raised,
      'accepted');
  finally
    if FileExists(SmallA) then
      DeleteFile(SmallA);
    if FileExists(SmallB) then
      DeleteFile(SmallB);
  end;
end;

{ The physical memory map after a reset. Physical addresses are written
  flat here: 080000 is where RAM starts. }
procedure TestResetMap;
var
  C: TCore;
  B: TBoard;
  Img, Bad: array of Byte;
  I: LongWord;
  Ok: Boolean;
  Raised: Boolean;
begin
  Fresh(C, B);
  SetLength(Img, $8000);
  { A pattern that depends on the address, so a shifted or repeated image
    is noticed. }
  for I := 0 to $7FFF do
    Img[I] := Byte((I xor $A5) and $FF);
  B.Reset(Img, 0);
  Ok := True;
  for I := 0 to $FF do
    if B.Mem.ReadB(I) <> Byte((I xor $A5) and $FF) then
      Ok := False;
  Check('ROM image at 0x0', Ok, 'diff');
  Check('ROM window top intact',
    B.Mem.ReadB($7FFF) = Byte(($7FFF xor $A5) and $FF),
    Hex8(B.Mem.ReadB($7FFF)));
  Check('RAM at segment 8 starts zeroed', B.Mem.ReadB($080000) = 0,
    Hex8(B.Mem.ReadB($080000)));
  { Nothing answers at 3E0000 without a video card. An empty bus reads FF,
    and that is how the ROM finds out which cards are present. }
  Check('open bus reads 0xFF with no responder',
    B.Mem.ReadB($3E0000) = $FF, Hex8(B.Mem.ReadB($3E0000)));
  B.Mem.WriteB($3E0000, $00);
  Check('open bus writes ignored', B.Mem.ReadB($3E0000) = $FF,
    Hex8(B.Mem.ReadB($3E0000)));
  B.Mem.WriteB($100, $00);
  Check('ROM writes ignored (read-only)',
    B.Mem.ReadB($100) = Byte(($100 xor $A5) and $FF), Hex8(B.Mem.ReadB($100)));
  { Invalid arguments: the image must be 32 KB and the RAM size a multiple
    of 64 KB below the upper limit. }
  SetLength(Bad, $7000);
  Raised := False;
  try
    B.Reset(Bad, 0);
  except
    on E: EMachineError do Raised := True;
  end;
  Check('wrong-size image rejected', Raised, 'accepted');
  SetLength(Bad, 0);
  Raised := False;
  try
    B.Reset(Bad, 100);
  except
    on E: EMachineError do Raised := True;
  end;
  Check('ram_kb must be a 64 multiple', Raised, 'accepted');
  Raised := False;
  try
    B.Reset(Bad, 4096);
  except
    on E: EMachineError do Raised := True;
  end;
  Check('ram_kb upper bound', Raised, 'accepted');
  C.Free;
end;

{ Boots a tiny ROM built here, so the reset sequence is tested without the
  copyrighted one. }
procedure TestSyntheticRomBoot;
var
  C: TCore;
  B: TBoard;
  Img: array of Byte;
  I: LongWord;
begin
  Fresh(C, B);
  SetLength(Img, $8000);
  for I := 0 to $7FFF do
    Img[I] := 0;
  { The first words are the reset record: word 1 is the FCW, and words 2
    and 3 are the PC. }
  ImgWord(Img, 0, $E81B);
  ImgWord(Img, 2, $C000);
  ImgWord(Img, 4, $0000);
  ImgWord(Img, 6, $0020);
  { LD R0,#1234, then LD R1,#BEEF, then JR to itself. }
  ImgWord(Img, $20, $2100);
  ImgWord(Img, $22, $1234);
  ImgWord(Img, $24, $2101);
  ImgWord(Img, $26, $BEEF);
  ImgWord(Img, $28, $E800);
  B.Reset(Img, 0);
  Check('reset FCW from word 2', C.Fcw = $C000, Hex16(C.Fcw));
  Check('reset PC from longword at 4', C.Pc = $20, IntToHex(C.Pc, 6));
  for I := 1 to 4 do
    Step(C);
  Check('code executed: R0 loaded', C.Rw(0) = $1234, Hex16(C.Rw(0)));
  Check('code executed: R1 loaded', C.Rw(1) = $BEEF, Hex16(C.Rw(1)));
  C.Free;
end;

{ Runs the first 5000 instructions of the real ROM (or of any other ROM in
  its place) on the full machine. }
procedure TestRealRomGate;
var
  C: TCore;
  B: TBoard;
  Img: TByteDyn;
  I: Integer;
  MaxPc: LongWord;
  SeenInit: Boolean;
  Raised: Boolean;
  ErrMsg: string;
begin
  if not HaveRoms then
  begin
    Skip('real ROM execution gate');
    Exit;
  end;
  MakeServerRoms(C, B);
  Check('reset FCW is the ROM PSA word 1', C.Fcw = $C000, Hex16(C.Fcw));
  if HaveRealRoms then
    Check('reset PC = 0x38', C.Pc = $38, IntToHex(C.Pc, 6))
  else
  begin
    { any other boot image: PC from its own PSA longword offset word }
    InterleaveBootRoms(RomLoPath, RomHiPath, Img);
    Check('reset PC = the image''s PSA offset word',
      C.Pc = ((LongWord(Img[6]) shl 8) or Img[7]), IntToHex(C.Pc, 6));
  end;
  { Remember the highest PC and whether the vector-copy loop was seen. }
  MaxPc := 0;
  SeenInit := False;
  Raised := False;
  ErrMsg := '';
  try
    for I := 1 to 5000 do
    begin
      if C.Pc > MaxPc then
        MaxPc := C.Pc;
      if (C.Pc >= $6E) and (C.Pc <= $7E) then
        SeenInit := True;
      B.Step;
    end;
  except
    on E: EMachineError do
    begin
      Raised := True;
      ErrMsg := E.Message;
    end;
  end;
  Check('5000 steps without core error', not Raised, ErrMsg);
  Check('PC stayed in the segment-0 ROM window', MaxPc < $6800,
    IntToHex(MaxPc, 6));
  { 0x6E..0x7E is the Commodore EPROM's vector-copy loop: an address pin
    that only applies to that image }
  if HaveRealRoms then
    Check('passed through the 0x6e-0x7e vector init loop', SeenInit,
      'init loop not seen')
  else
    Skip('vector init loop address (Commodore EPROM pin)');
  C.Free;
end;

{ The ROM window ends exactly at 7FFF. }
procedure TestRomWindowBoundary;
var
  C: TCore;
  B: TBoard;
  Img: array of Byte;
  I: LongWord;
begin
  Fresh(C, B);
  SetLength(Img, $8000);
  for I := 0 to $7FFF do
    Img[I] := Byte((I xor $A5) and $FF);
  B.Reset(Img, 0);
  Check('last ROM byte readable',
    B.Mem.ReadB($7FFF) = Byte(($7FFF xor $A5) and $FF),
    Hex8(B.Mem.ReadB($7FFF)));
  Check('first byte past the ROM window is open bus',
    B.Mem.ReadB($8000) = $FF, Hex8(B.Mem.ReadB($8000)));
  C.Free;
end;

{ The smallest RAM that is allowed: one 64 KB segment. }
procedure TestRamLowerBound;
var
  C: TCore;
  B: TBoard;
  Img: array of Byte;
  I: LongWord;
  Raised: Boolean;
begin
  Fresh(C, B);
  SetLength(Img, $8000);
  for I := 0 to $7FFF do
    Img[I] := 0;
  Raised := False;
  try
    B.Reset(Img, 64);
  except
    on E: EMachineError do Raised := True;
  end;
  Check('ram_kb=64 accepted', not Raised, 'raised');
  B.Mem.WriteB($080000, $42);
  Check('first RAM segment writable', B.Mem.ReadB($080000) = $42,
    Hex8(B.Mem.ReadB($080000)));
  B.Mem.WriteB($08FFFF, $24);
  Check('top of the 64K RAM segment writable', B.Mem.ReadB($08FFFF) = $24,
    Hex8(B.Mem.ReadB($08FFFF)));
  Check('segment past the RAM window is open bus',
    B.Mem.ReadB($090000) = $FF, Hex8(B.Mem.ReadB($090000)));
  C.Free;
end;

{ Runs the suite; returns 0 when every check passed. }
function RunBoardReset: Integer;
begin
  ResetCounts;
  TestInterleave;
  TestInterleaveEdges;
  TestResetMap;
  TestSyntheticRomBoot;
  TestRealRomGate;
  TestRomWindowBoundary;
  TestRamLowerBound;
  Result := Summary('board');
end;

end.

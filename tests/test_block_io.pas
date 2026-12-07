{$mode objfpc}{$H+}{$B+}
unit test_block_io;

{ Block I/O instruction suite (ports tests/test_z8001_block_io.py):
  register roles swap between IN and OUT, counter decrement, PV law,
  repeat via cc bit 3, privileged. 24 checks.
}

interface

function RunBlockIO: Integer;

implementation

uses
  SysUtils, C900P.Cpu.K, C900P.Cpu, C900P.Bus, z8001_kit;

function FreshIO(Port: LongWord; const Reads: array of Byte;
  out Dev: TPortDev): TCore;
var
  B: TBus;
begin
  Result := TCore.Create;
  Result.Fcw := Result.Fcw or $C000;
  B := TBus.Create;
  Dev := TPortDev.Create(Port, Reads);
  B.Attach(Dev.RangeLo, Dev.RangeHi, Dev);
  WireBus(Result, B);
end;

procedure SetupIO(C: TCore; Op, W2: Word; AddrReg: Integer; Addr: LongWord;
  PortReg: Integer; Port: LongWord; CntReg: Integer; Cnt: Word;
  const Data: array of Byte);
var
  I: Integer;
begin
  C.WrW($100, Op);
  C.WrW($102, W2);
  C.SetRw(AddrReg, ((Addr and $7F0000) shl 8) shr 16);
  C.SetRw(AddrReg + 1, Addr and $FFFF);
  C.SetRw(PortReg, Port);
  C.SetRw(CntReg, Cnt);
  for I := 0 to High(Data) do
    C.Mem^[Addr + I] := Data[I];
  C.SetPcLong($100);
  Step(C);
end;

procedure TestOutibInc;
var
  C: TCore;
  Dev: TPortDev;
begin
  C := FreshIO($1234, [], Dev);
  SetupIO(C, $3A42, $0318, 4, $21000, 1, $1234, 3, 2, [$AB, $CD, $EF]);
  Check('outib: byte moved to standard port',
        (Length(Dev.Writes) = 1) and (Dev.Writes[0].Mode = 0) and
        (Dev.Writes[0].Val = $AB), '');
  Check('outib: addr reg advanced +1', C.Rw(5) = $1001, Hex16(C.Rw(5)));
  Check('outib: counter decremented', C.Rw(3) = 1, Hex16(C.Rw(3)));
  Check('outib: PV cleared while count remains', (C.Fcw and $0010) = 0,
        Hex16(C.Fcw));
  C.Free;
end;

procedure TestOutibRepeat;
var
  C: TCore;
  Dev: TPortDev;
  Guard: Integer;
begin
  C := FreshIO($1234, [], Dev);
  SetupIO(C, $3A42, $0310, 4, $21000, 1, $1234, 3, 3, [$11, $22, $33]);
  Guard := 0;
  while (C.Pc <> $104) and (Guard < 100) do
  begin
    Step(C);
    Inc(Guard);
  end;
  Check('outibr: all three bytes streamed',
        (Length(Dev.Writes) = 3) and (Dev.Writes[0].Val = $11) and
        (Dev.Writes[1].Val = $22) and (Dev.Writes[2].Val = $33), '');
  Check('outibr: counter exhausted', C.Rw(3) = 0, Hex16(C.Rw(3)));
  Check('outibr: PV set at exhaustion (Z untouched)',
        (C.Fcw and $0010) = $0010, Hex16(C.Fcw));
  Check('outibr: pc past the instruction', C.Pc = $104, IntToHex(C.Pc, 4));
  C.Free;
end;

procedure TestInibInc;
var
  C: TCore;
  Dev: TPortDev;
begin
  C := FreshIO($1234, [$5A, $5B], Dev);
  SetupIO(C, $3A00, $0628, 2, $21000, 0, $1234, 6, 2, []);
  Check('inib: port byte stored at pair', C.Mem^[$21000] = $5A,
        Hex8(C.Mem^[$21000]));
  Check('inib: addr reg advanced', C.Rw(3) = $1001, Hex16(C.Rw(3)));
  Check('inib: counter decremented', C.Rw(6) = 1, Hex16(C.Rw(6)));
  Check('inib: port register untouched by the transfer', C.Rw(0) = $1234,
        Hex16(C.Rw(0)));
  C.Free;
end;

procedure TestWordDecSpecial;
var
  C: TCore;
  Dev: TPortDev;
begin
  C := FreshIO($0505, [], Dev);
  SetupIO(C, $3B42, $0318, 4, $21000, 1, $0505, 3, 2, [$12, $34, $56, $78]);
  Check('outi: word moved to port',
        (Length(Dev.Writes) = 1) and (Dev.Writes[0].Val = $1234), '');
  Check('outi: addr reg advanced +2', C.Rw(5) = $1002, Hex16(C.Rw(5)));
  C.Free;

  C := FreshIO($0505, [], Dev);
  SetupIO(C, $3A4A, $0318, 4, $21010, 1, $0505, 3, 2, [$EE, $DD]);
  Check('outdb: byte at the pointer moved',
        (Length(Dev.Writes) = 1) and (Dev.Writes[0].Val = $EE), '');
  Check('outdb: addr reg decremented', C.Rw(5) = $100F, Hex16(C.Rw(5)));
  C.Free;

  C := FreshIO($01FC, [], Dev);
  SetupIO(C, $3A43, $0318, 4, $21000, 1, $01FC, 3, 2, [$09]);
  Check('soutib: byte moved to special I/O port',
        (Length(Dev.Writes) = 1) and (Dev.Writes[0].Mode = 1) and
        (Dev.Writes[0].Val = $09), '');
  C.Free;
end;

procedure TestPrivilege;
var
  C: TCore;
  Dev: TPortDev;
begin
  C := FreshIO($1234, [], Dev);
  C.Fcw := C.Fcw and not $4000;
  C.WrW($100, $3A42);
  C.WrW($102, $0318);
  C.SetPcLong($100);
  Step(C);
  Check('outib in normal mode traps', C.TrapReq <> 0, 'no trap');
  Check('no port traffic on trap', Length(Dev.Writes) = 0, '');
  C.Free;
end;

procedure TestCounterOneSingleShot;
var
  C: TCore;
  Dev: TPortDev;
begin
  C := FreshIO($1234, [], Dev);
  SetupIO(C, $3A42, $0310, 4, $21000, 1, $1234, 3, 1, [$AB, $CD]);
  Check('counter=1 streams exactly one byte',
    (Length(Dev.Writes) = 1) and (Dev.Writes[0].Val = $AB), '');
  Check('counter=1 exhausts to 0', C.Rw(3) = 0, Hex16(C.Rw(3)));
  Check('counter=1 sets PV at once', (C.Fcw and $0010) = $0010,
    Hex16(C.Fcw));
  Check('counter=1 pc past the instruction', C.Pc = $104,
    IntToHex(C.Pc, 4));
  C.Free;
end;

procedure TestAddrDecrementWrap;
var
  C: TCore;
  Dev: TPortDev;
begin
  C := FreshIO($0505, [], Dev);
  SetupIO(C, $3A4A, $0318, 4, $20000, 1, $0505, 3, 2, [$EE, $DD]);
  Check('outdb at offset 0 wraps the pointer', C.Rw(5) = $FFFF,
    Hex16(C.Rw(5)));
  C.Free;
end;

function RunBlockIO: Integer;
begin
  ResetCounts;
  TestOutibInc;
  TestOutibRepeat;
  TestInibInc;
  TestWordDecSpecial;
  TestPrivilege;
  TestCounterOneSingleShot;
  TestAddrDecrementWrap;
  Result := Summary('block-io');
end;

end.

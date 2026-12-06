{$mode objfpc}{$H+}
unit C900P.Cpu;

{ Z8001 core scaffolding: the project-wide memory/encoding laws
  (spec 01 section 3.1). The full register file, trap machinery and
  instruction dispatch land in M1; this unit carries the laws every
  later unit depends on.

  Laws [C - reference c900/board.py, c900/loader.py]:
  - memory words are stored big-endian (matches MAME and the ROM loader)
  - segmented address: linear = (seg and $7F) shl 16 or offset
  - physical address space: 8 MB ($000000-$7FFFFF)
  - boot ROM window: interleaved 32 KB image at $0000-$7FFF, read-only
  - open bus (no responder): memory reads return $FF, I/O reads $00
}

interface

const
  MEM_SIZE      = 8 * 1024 * 1024;  { physical address space, bytes }
  ROM_WINDOW    = $8000;            { boot ROM window $0000-$7FFF }
  OPEN_BUS_MEM  = $FF;              { unpopulated memory read }
  FIRST_RAM_SEG = 8;                { motherboard DRAM starts at segment 8 }
  CPU_CLOCK_HZ  = 6000000;          { prototype default [S: Hughes spec 2.1.1] }

  { FCW flag bits (word-sized FCW) [C: c900/cpu/z8001_k.py] }
  F_C  = $0080;
  F_Z  = $0040;
  F_S  = $0020;
  F_PV = $0010;
  F_H  = $0008;
  F_DA = $0004;
  F_SEG = $0002;
  F_SN = $0001;

type
  TByteArray = array[0..MEM_SIZE - 1] of Byte;
  PByteArray = ^TByteArray;

  TCore = record
    Mem: PByteArray;
  end;
  PCore = ^TCore;

function LinearAddr(Seg, Off: LongWord): LongWord; inline;
function ReadWordBE(Mem: PByteArray; Addr: LongWord): Word; inline;
procedure WriteWordBE(Mem: PByteArray; Addr: LongWord; Value: Word); inline;

implementation

function LinearAddr(Seg, Off: LongWord): LongWord;
begin
  Result := ((Seg and $7F) shl 16) or (Off and $FFFF);
end;

function ReadWordBE(Mem: PByteArray; Addr: LongWord): Word;
begin
  Result := (Mem^[Addr and $7FFFFF] shl 8) or Mem^[(Addr + 1) and $7FFFFF];
end;

procedure WriteWordBE(Mem: PByteArray; Addr: LongWord; Value: Word);
begin
  Mem^[Addr and $7FFFFF] := (Value shr 8) and $FF;
  Mem^[(Addr + 1) and $7FFFFF] := Value and $FF;
end;

end.

{$mode objfpc}{$H+}{$B+}
unit z8001_kit;

{ Shared test kit (ports tests/_z8001_kit.py): check/summary accounting
  in the house print format, the asm() assembler port, and the
  fresh/load/step/seg_pair harness helpers.
}

interface

uses
  Classes, SysUtils,
  C900P.Cpu.K, C900P.Cpu, C900P.Bus, C900P.Board, C900P.Machine;

var
  { Running totals of the suite that is running now. Every suite clears
    them first (ResetCounts), adds to them through Check and Skip, and
    prints them last (Summary). }
  PassCount: Integer;
  FailCount: Integer;
  SkipCount: Integer;

{ One test assertion. Label_ says what must hold; Detail is printed only on
  failure, so callers put the value they really got there. }
procedure Check(const Label_: string; Cond: Boolean; const Detail: string = '');
{ Counts a check that could not run here, normally because the boot ROMs
  are not on this machine. A skip never makes a suite fail. }
procedure Skip(const Label_: string);
procedure ResetCounts;
{ Prints the suite's last line and returns its exit value: 0 when all is
  well, 1 when any check failed. }
function Summary(const SuiteName: string): Integer;

{ Scratch bus device recording traffic on one port (ports block-io suite) }
type
  TWriteRec = record
    Mode: LongWord;  { which I/O space: 0 = standard, 1 = special }
    Val: Word;  { byte or word the CPU sent }
  end;

  TPortDev = class(TBusDevice)
  public
    Port: LongWord;  { the only port this device answers on }
    Writes: array of TWriteRec;  { everything written, in order }
    Reads: array of Byte;  { bytes to hand out, in order }
    ReadIdx: Integer;  { next entry of Reads }
    constructor Create(APort: LongWord; const AReads: array of Byte);
    function RangeLo: LongWord; override;
    function RangeHi: LongWord; override;
    function Read(Mode, Addr: LongWord): Byte; override;
    procedure Write(Mode, Addr: LongWord; Value: Byte); override;
    function ReadW(Mode, Addr: LongWord): Word; override;
    procedure WriteW(Mode, Addr: LongWord; Value: Word); override;
  end;

  { Wires a bus into a bare CPU's I/O hooks without a Board. }
  TIoWire = class(TObject)
  public
    Bus: TBus;
    constructor Create(ABus: TBus);
    function ReadB(Mode, Port: LongWord): Byte;
    function ReadW(Mode, Port: LongWord): Word;
    procedure WriteB(Mode, Port: LongWord; V: Byte);
    procedure WriteW(Mode, Port: LongWord; V: Word);
  end;

{ Routes the I/O instructions of a bare CPU to the bus B. }
procedure WireBus(C: TCore; B: TBus);
{ Writes one 8-byte entry of the program status area (the Z8001's vector
  table): the FCW and the PC that a trap loads. }
procedure PsaEntry(Mem: PByteArray; Base: LongWord; Fcw: Word; Seg: Word; Off: Word);
{ Stores a list of words in memory, high byte first, as the Z8000 does. }
procedure WordsAt(Mem: PByteArray; Addr: LongWord; const Words: array of Word);

function Hex16(V: Word): string;
function Hex8(V: Byte): string;

{ Asset paths + ROM-gate helpers (M5). The boot EPROMs are untracked
  (assets/roms/, fetched via tools/fetch_roms.sh); the Coherent disk
  images are committed under assets/ per spec 01 section 2. }
const
  RomLoPath = 'assets/roms/EPROM_C_900_boot-L_V_1.0.bin';
  RomHiPath = 'assets/roms/EPROM_C_900_boot-H_V_1.0.bin';
  ImageHiRes = 'assets/Coherent.0.7.3.Vol1.Hi.Res.bin';
  ImageLoRes = 'assets/Coherent.0.7.3.Vol1.Low.Res.bin';

function HaveRoms: Boolean;
{ True only when assets/roms holds the Commodore EPROM pair itself
  (FNV-1a 64 of the interleaved 32 KB image pinned; fetch_roms.sh pins
  the files' MD5s). Real-ROM byte pins use this; with any other ROM pair
  in the slots (the synthetic ROM in the synthrom workflow) they skip. }
function HaveRealRoms: Boolean;
function HaveAssets: Boolean;
procedure MakeServerRoms(out C: TCore; out B: TBoard);
{ FNV-1a, 64 bits: a small hash that pins file contents without a library. }
function Fnv64Buf(const Buf: array of Byte): QWord;
{ Tap user-mode write(4) syscalls the way the Python suites wrap
  _deliver_trap: call BEFORE B.Step, when TrapReq is still pending. }
function TapWrite4(C: TCore): Boolean;

type
  { The operand fields of one instruction word. The letters are those used
    in the layout names of the opcode table: s and d are the source and
    destination registers, i a small immediate, c a condition code, x an
    index register, a, r and b other registers. Dsp is a branch distance. }
  TAsmF = record
    S, D, I, C, X, Imm, A, R, B, Dsp: Integer;
  end;

{ A one-word assembler. Handler is the layout name used in the Zilog tables
  and in opmap.inc, such as ZA1_ssss_dddd: "Z", then the fixed high hex
  digits, then one token for each remaining 4-bit field. The fields come
  from the arguments; -1 means "not used by this layout". Only the first
  instruction word is built, so tests add extension words themselves. }
function AsmWord(const Handler: string; S: Integer = -1; D: Integer = -1;
  I: Integer = -1; C: Integer = -1; X: Integer = -1; Imm: Integer = 0;
  A: Integer = -1; R: Integer = -1; B: Integer = -1; Dsp: Integer = 0): Word;

{ A new CPU as it comes out of the constructor: segmented, system mode. }
function Fresh: TCore;
{ A new CPU with FCW = 0: non-segmented and normal mode. Addresses are then
  plain 16-bit offsets, which suits the edge-case suite. }
function FreshEdge: TCore;
{ Stores an instruction (and anything after it) at Addr. }
procedure Load(C: TCore; const Words: array of Word; Addr: LongWord = 0);
{ Stores the words at Addr, points the PC there and runs one instruction.
  This is how nearly every CPU test runs its instruction. }
procedure Step1(C: TCore; const Words: array of Word; Addr: LongWord = 0);
{ Loads a register pair with a segmented address: segment number in the
  high half of the even register, offset in the odd one. }
procedure SegPair(C: TCore; Pair: Integer; Seg: Word; Off: Word);

implementation

uses
  C900P.Loader;

{ The next three routines are the whole test framework. Nothing here raises
  an exception, so one failed check never hides the ones after it. }
procedure Check(const Label_: string; Cond: Boolean; const Detail: string);
begin
  if Cond then
    Inc(PassCount)
  else
  begin
    Inc(FailCount);
    WriteLn('FAIL: ', Label_, ' ', Detail);
  end;
end;

procedure Skip(const Label_: string);
begin
  Inc(SkipCount);
  WriteLn('SKIP: ', Label_);
end;

procedure ResetCounts;
begin
  PassCount := 0;
  FailCount := 0;
  SkipCount := 0;
end;

function Summary(const SuiteName: string): Integer;
begin
  WriteLn(SuiteName, ': ', PassCount, ' pass, ', FailCount, ' fail, ',
    SkipCount, ' skipped');
  if FailCount > 0 then
    Result := 1
  else
    Result := 0;
end;

constructor TPortDev.Create(APort: LongWord; const AReads: array of Byte);
var
  I: Integer;
begin
  inherited Create;
  Port := APort;
  SetLength(Reads, Length(AReads));
  for I := 0 to High(AReads) do
    Reads[I] := AReads[I];
  ReadIdx := 0;
  SetLength(Writes, 0);
end;

function TPortDev.RangeLo: LongWord;
begin
  Result := Port;
end;

function TPortDev.RangeHi: LongWord;
begin
  Result := Port;
end;

{ Hands out the prepared bytes one after another, then zeros. Any other
  port reads 0. }
function TPortDev.Read(Mode, Addr: LongWord): Byte;
begin
  if Addr = Port then
  begin
    if ReadIdx < Length(Reads) then
    begin
      Result := Reads[ReadIdx];
      Inc(ReadIdx);
    end
    else
      Result := 0;
  end
  else
    Result := 0;
end;

{ Records the write instead of doing anything with it. Mode shows whether
  the CPU used standard or special I/O. }
procedure TPortDev.Write(Mode, Addr: LongWord; Value: Byte);
begin
  if Addr = Port then
  begin
    SetLength(Writes, Length(Writes) + 1);
    Writes[High(Writes)].Mode := Mode;
    Writes[High(Writes)].Val := Value and $FFFF;
  end;
end;

{ A word read is two byte reads. Only the first one hits Port, so the low
  byte is always 0 here. }
function TPortDev.ReadW(Mode, Addr: LongWord): Word;
begin
  Result := (Word(Read(Mode, Addr)) shl 8) or Read(Mode, Addr + 1);
end;

{ Unlike ReadW, a word write is logged as one entry with all 16 bits. That
  lets a test tell OUT from OUTB. }
procedure TPortDev.WriteW(Mode, Addr: LongWord; Value: Word);
begin
  if Addr = Port then
  begin
    SetLength(Writes, Length(Writes) + 1);
    Writes[High(Writes)].Mode := Mode;
    Writes[High(Writes)].Val := Value;
  end;
end;

constructor TIoWire.Create(ABus: TBus);
begin
  inherited Create;
  Bus := ABus;
end;

{ Four thin forwarders. The CPU core calls plain method pointers for I/O,
  and these have the signature it expects. }
function TIoWire.ReadB(Mode, Port: LongWord): Byte;
begin
  Result := Bus.ReadIO(Mode, Port);
end;

function TIoWire.ReadW(Mode, Port: LongWord): Word;
begin
  Result := Bus.ReadIOW(Mode, Port);
end;

procedure TIoWire.WriteB(Mode, Port: LongWord; V: Byte);
begin
  Bus.WriteIO(Mode, Port, V);
end;

procedure TIoWire.WriteW(Mode, Port: LongWord; V: Word);
begin
  Bus.WriteIOW(Mode, Port, V);
end;

procedure WireBus(C: TCore; B: TBus);
var
  W: TIoWire;
begin
  { W is never freed: it must live as long as the CPU that points to it,
    and the test programs are short-lived. }
  W := TIoWire.Create(B);
  C.FIoReadB := @W.ReadB;
  C.FIoReadW := @W.ReadW;
  C.FIoWriteB := @W.WriteB;
  C.FIoWriteW := @W.WriteW;
end;

procedure PsaEntry(Mem: PByteArray; Base: LongWord; Fcw: Word; Seg: Word; Off: Word);
begin
  Mem^[Base] := 0;  { word 0 is reserved }
  Mem^[Base + 1] := 0;
  Mem^[Base + 2] := (Fcw shr 8) and $FF;  { word 1: new FCW }
  Mem^[Base + 3] := Fcw and $FF;
  Mem^[Base + 4] := $80 or ((Seg shr 8) and $7F);  { bit 15 set = long segmented address }
  Mem^[Base + 5] := Seg and $FF;
  Mem^[Base + 6] := (Off shr 8) and $FF;  { last word: new PC offset }
  Mem^[Base + 7] := Off and $FF;
end;

procedure WordsAt(Mem: PByteArray; Addr: LongWord; const Words: array of Word);
var
  I: Integer;
  A: LongWord;
begin
  A := Addr;
  for I := 0 to High(Words) do
  begin
    Mem^[A] := (Words[I] shr 8) and $FF;
    Mem^[A + 1] := Words[I] and $FF;
    A := A + 2;
  end;
end;

function Hex16(V: Word): string;
begin
  Result := IntToHex(V, 4);
end;

function Hex8(V: Byte): string;
begin
  Result := IntToHex(V, 2);
end;

{ Value of one hex digit, upper or lower case. }
function HexVal(Ch: Char): Integer;
begin
  if (Ch >= '0') and (Ch <= '9') then
    Result := Ord(Ch) - Ord('0')
  else
    Result := Ord(UpCase(Ch)) - Ord('A') + 10;
end;

{ Splits a layout name at its underscores. The caller frees the list. }
function SplitToks(const S: string): TStringList;
var
  Rest: string;
  P: Integer;
begin
  Result := TStringList.Create;
  Rest := S;
  while Rest <> '' do
  begin
    P := Pos('_', Rest);
    if P = 0 then
    begin
      Result.Add(Rest);
      Rest := '';
    end
    else
    begin
      Result.Add(Copy(Rest, 1, P - 1));
      Rest := Copy(Rest, P + 1, MaxInt);
    end;
  end;
end;

{ Picks the argument that a register token stands for, by its first letter.
  An unused field (-1) becomes 0. }
function FieldVal(Letter: Char; S, D, I, C, X, A, R, B: Integer): Integer;
begin
  case Letter of
    's': Result := S;
    'd': Result := D;
    'a': Result := A;
    'r': Result := R;
    'b': Result := B;
  else Result := C;
  end;
  if Result < 0 then
    Result := 0;
end;

function AsmWord(const Handler: string; S, D, I, C, X, Imm, A, R, B,
  Dsp: Integer): Word;
var
  Toks: TStringList;
  Prefix: string;
  K, J, Idx, V, Shift: Integer;
  Tok: string;
  AllHex: Boolean;
begin
  Toks := SplitToks(Handler);
  try
    { The first token is "Z" and the fixed hex digits. Idx counts the 4-bit
      fields from 3 (the top one) down to 0. }
    Prefix := Copy(Toks[0], 2, MaxInt);
    Result := 0;
    Idx := 3;
    for J := 1 to Length(Prefix) do
    begin
      Result := Result or (Word(HexVal(Prefix[J])) shl (4 * Idx));
      Dec(Idx);
    end;
    for K := 1 to Toks.Count - 1 do
    begin
      Tok := Toks[K];
      { ZC is the short LDB: its 8-bit immediate sits in the opcode word
        itself. All other immediates and addresses are extension words, so
        the token walk can stop there. }
      if (Handler = 'ZC_dddd_imm8') and (Tok = 'imm8') then
      begin
        Result := Result or (Word(Imm) and $FF);
        Break;
      end;
      if (Tok = 'imm8') or (Tok = 'imm16') or (Tok = 'imm32') or
         (Tok = 'addr') then
        Break;
      { The branch distance fills the rest of the word: 8 bits for JR, 12
        for CALR, and 7 plus a direction bit for DBJNZ and DJNZ. }
      if (Tok = 'dsp8') or (Tok = 'dsp12') then
      begin
        if Tok = 'dsp8' then
          Result := Result or (Word(Dsp) and $FF)
        else
          Result := Result or (Word(Dsp) and $FFF);
        Break;
      end;
      if (Tok = '0dsp7') or (Tok = '1dsp7') then
      begin
        Result := Result or (Word(Dsp) and $7F);
        if Tok = '1dsp7' then
          Result := Result or $80;
        Break;
      end;
      { From here every token is one 4-bit field. V gets its value. }
      if (Tok = 'dddd') or (Tok = 'ssss') or (Tok = 'aaaa') or
         (Tok = 'rrrr') or (Tok = 'bbbb') or (Tok = 'ddN0') or
         (Tok = 'ssN0') then
        V := FieldVal(Tok[1], S, D, I, C, X, A, R, B)
      else if Tok = 'cccc' then
        V := C
      else if (Tok = 'imm4') or (Tok = 'imm4m1') or (Tok = 'nmin1') or
              (Tok = 'imm1or2') then
        V := I
      else if (Tok = 'x000') or (Tok = 'xxxx') then
        V := X
      else if Tok = '0ccc' then
        V := C
      else if Tok = '1ccc' then
        V := 8 or C
      { "00ii" and "01ii": two fixed bits, then a 2-bit immediate (DI and
        EI). }
      else if (Tok = '00ii') or (Tok = '01ii') then
        V := (Ord(Tok[2]) - Ord('0')) * 4 or (I and 3)
      { "00I0" and so on: the rotate group. Bit 1 chooses a rotation by one
        or by two places. }
      else if (Tok = '00I0') or (Tok = '01I0') or (Tok = '10I0') or
              (Tok = '11I0') then
        V := ((Ord(Tok[1]) - Ord('0')) * 2 + (Ord(Tok[2]) - Ord('0'))) * 4 or
             ((I and 1) * 2)
      { Anything else with four characters must be a fixed bit pattern such
        as 0001. A token this code does not know is an error in the test,
        so it raises instead of guessing. }
      else if Length(Tok) = 4 then
      begin
        AllHex := True;
        for J := 1 to Length(Tok) do
          if not (UpCase(Tok[J]) in ['0'..'9', 'A'..'F']) then
            AllHex := False;
        if AllHex then
          V := (Ord(Tok[1]) - Ord('0')) * 8 + (Ord(Tok[2]) - Ord('0')) * 4 +
               (Ord(Tok[3]) - Ord('0')) * 2 + (Ord(Tok[4]) - Ord('0'))
        else
          raise EMachineError.Create('unhandled token ' + Tok + ' in ' + Handler);
      end
      else
        raise EMachineError.Create('unhandled token ' + Tok + ' in ' + Handler);
      if Idx < 0 then
        Break;
      Shift := 4 * Idx;
      { Merge the field and move one 4-bit place to the right. }
      Result := Result or (Word(V and 15) shl Shift);
      Dec(Idx);
    end;
  finally
    Toks.Free;
  end;
end;

function Fresh: TCore;
begin
  Result := TCore.Create;
end;

function FreshEdge: TCore;
begin
  Result := TCore.Create;
  Result.Fcw := 0;
end;

{ Same as WordsAt, but on the CPU's own memory. }
procedure Load(C: TCore; const Words: array of Word; Addr: LongWord);
var
  I: Integer;
  A: LongWord;
begin
  A := Addr;
  for I := 0 to High(Words) do
  begin
    C.Mem^[A] := (Words[I] shr 8) and $FF;
    C.Mem^[A + 1] := Words[I] and $FF;
    A := A + 2;
  end;
end;

procedure Step1(C: TCore; const Words: array of Word; Addr: LongWord);
begin
  Load(C, Words, Addr);
  C.Pc := Addr;
  Step(C);
end;

procedure SegPair(C: TCore; Pair: Integer; Seg: Word; Off: Word);
begin
  { Pair and $E clears the lowest bit, so either register of the pair may
    be named. The segment number goes in bits 14 to 8. }
  C.SetRw(Pair and $E, (Seg and $7F) shl 8);
  C.SetRw((Pair and $E) or 1, Off and $FFFF);
end;

function HaveRoms: Boolean;
begin
  Result := FileExists(RomLoPath) and FileExists(RomHiPath);
end;

const
  { Hash of the real Commodore boot ROM pair after interleaving. A constant
    instead of the ROM itself, which is copyrighted and is not in this
    repository. }
  REAL_ROM_FNV64 = QWord($2d4209bfe40d7d56);

{ Any failure to read or combine the files means "not the real ROMs", never
  an error. }
function HaveRealRoms: Boolean;
var
  Img: TByteDyn;
begin
  Result := False;
  if not HaveRoms then
    Exit;
  try
    if not InterleaveBootRoms(RomLoPath, RomHiPath, Img) then
      Exit;
  except
    on EMachineError do
      Exit;
  end;
  Result := (Length(Img) = $8000) and (Fnv64Buf(Img) = REAL_ROM_FNV64);
end;

function HaveAssets: Boolean;
begin
  Result := HaveRoms and FileExists(ImageHiRes);
end;

{ The usual machine for the ROM tests: server configuration with 1 MB of
  RAM and, when it is there, the Hi.Res Coherent image as hard disk. }
procedure MakeServerRoms(out C: TCore; out B: TBoard);
var
  Hd: string;
begin
  Hd := '';
  if FileExists(ImageHiRes) then
    Hd := ImageHiRes;
  MakeMachine('server', C, B, Hd, '', RomLoPath, RomHiPath, 1024);
end;

function Fnv64Buf(const Buf: array of Byte): QWord;
var
  I: Integer;
  H: QWord;
begin
  H := QWord($cbf29ce484222325);  { FNV-1a 64-bit offset basis }
  for I := 0 to High(Buf) do
    H := (H xor Buf[I]) * QWord($100000001b3);  { xor the byte, then multiply by the FNV prime }
  Result := H;
end;

{ True when user code has just executed SC #4, which is write() in
  Coherent. The caller then finds the character in a register. }
function TapWrite4(C: TCore): Boolean;
begin
  Result := (C.TrapReq = TRAP_SYSCALL) and (not C.SysMode) and
            ((C.TrapOpWord and $FF) = 4);
end;

end.

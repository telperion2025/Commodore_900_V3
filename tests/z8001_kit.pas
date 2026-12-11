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
  PassCount: Integer;
  FailCount: Integer;
  SkipCount: Integer;

procedure Check(const Label_: string; Cond: Boolean; const Detail: string = '');
procedure Skip(const Label_: string);
procedure ResetCounts;
function Summary(const SuiteName: string): Integer;

{ Scratch bus device recording traffic on one port (ports block-io suite) }
type
  TWriteRec = record
    Mode: LongWord;
    Val: Word;
  end;

  TPortDev = class(TBusDevice)
  public
    Port: LongWord;
    Writes: array of TWriteRec;
    Reads: array of Byte;
    ReadIdx: Integer;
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

procedure WireBus(C: TCore; B: TBus);
procedure PsaEntry(Mem: PByteArray; Base: LongWord; Fcw: Word; Seg: Word; Off: Word);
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
function Fnv64Buf(const Buf: array of Byte): QWord;
{ Tap user-mode write(4) syscalls the way the Python suites wrap
  _deliver_trap: call BEFORE B.Step, when TrapReq is still pending. }
function TapWrite4(C: TCore): Boolean;

type
  TAsmF = record
    S, D, I, C, X, Imm, A, R, B, Dsp: Integer;
  end;

function AsmWord(const Handler: string; S: Integer = -1; D: Integer = -1;
  I: Integer = -1; C: Integer = -1; X: Integer = -1; Imm: Integer = 0;
  A: Integer = -1; R: Integer = -1; B: Integer = -1; Dsp: Integer = 0): Word;

function Fresh: TCore;
function FreshEdge: TCore;
procedure Load(C: TCore; const Words: array of Word; Addr: LongWord = 0);
procedure Step1(C: TCore; const Words: array of Word; Addr: LongWord = 0);
procedure SegPair(C: TCore; Pair: Integer; Seg: Word; Off: Word);

implementation

uses
  C900P.Loader;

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

procedure TPortDev.Write(Mode, Addr: LongWord; Value: Byte);
begin
  if Addr = Port then
  begin
    SetLength(Writes, Length(Writes) + 1);
    Writes[High(Writes)].Mode := Mode;
    Writes[High(Writes)].Val := Value and $FFFF;
  end;
end;

function TPortDev.ReadW(Mode, Addr: LongWord): Word;
begin
  Result := (Word(Read(Mode, Addr)) shl 8) or Read(Mode, Addr + 1);
end;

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
  W := TIoWire.Create(B);
  C.FIoReadB := @W.ReadB;
  C.FIoReadW := @W.ReadW;
  C.FIoWriteB := @W.WriteB;
  C.FIoWriteW := @W.WriteW;
end;

procedure PsaEntry(Mem: PByteArray; Base: LongWord; Fcw: Word; Seg: Word; Off: Word);
begin
  Mem^[Base] := 0;
  Mem^[Base + 1] := 0;
  Mem^[Base + 2] := (Fcw shr 8) and $FF;
  Mem^[Base + 3] := Fcw and $FF;
  Mem^[Base + 4] := $80 or ((Seg shr 8) and $7F);
  Mem^[Base + 5] := Seg and $FF;
  Mem^[Base + 6] := (Off shr 8) and $FF;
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

function HexVal(Ch: Char): Integer;
begin
  if (Ch >= '0') and (Ch <= '9') then
    Result := Ord(Ch) - Ord('0')
  else
    Result := Ord(UpCase(Ch)) - Ord('A') + 10;
end;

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
      if (Handler = 'ZC_dddd_imm8') and (Tok = 'imm8') then
      begin
        Result := Result or (Word(Imm) and $FF);
        Break;
      end;
      if (Tok = 'imm8') or (Tok = 'imm16') or (Tok = 'imm32') or
         (Tok = 'addr') then
        Break;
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
      else if (Tok = '00ii') or (Tok = '01ii') then
        V := (Ord(Tok[2]) - Ord('0')) * 4 or (I and 3)
      else if (Tok = '00I0') or (Tok = '01I0') or (Tok = '10I0') or
              (Tok = '11I0') then
        V := ((Ord(Tok[1]) - Ord('0')) * 2 + (Ord(Tok[2]) - Ord('0'))) * 4 or
             ((I and 1) * 2)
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
  C.SetRw(Pair and $E, (Seg and $7F) shl 8);
  C.SetRw((Pair and $E) or 1, Off and $FFFF);
end;

function HaveRoms: Boolean;
begin
  Result := FileExists(RomLoPath) and FileExists(RomHiPath);
end;

const
  REAL_ROM_FNV64 = QWord($2d4209bfe40d7d56);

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
  H := QWord($cbf29ce484222325);
  for I := 0 to High(Buf) do
    H := (H xor Buf[I]) * QWord($100000001b3);
  Result := H;
end;

function TapWrite4(C: TCore): Boolean;
begin
  Result := (C.TrapReq = TRAP_SYSCALL) and (not C.SysMode) and
            ((C.TrapOpWord and $FF) = 4);
end;

end.

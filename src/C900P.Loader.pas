{$mode objfpc}{$H+}{$B+}
unit C900P.Loader;

{ ROM / image loading (ports c900/loader.py). The boot EPROM pair
  interleaves into the 32 KB read-only window: EVEN bytes from boot-H,
  ODD from boot-L [C: PHK's annotated disassembly anchors].
}

interface

uses
  Classes, SysUtils, C900P.Cpu.K;

type
  TByteDyn = array of Byte;

{ Read the two boot EPROM files and merge them into the 32 KB image the CPU
  sees. Raises EMachineError if a file is missing or the sizes are wrong. }
function InterleaveBootRoms(const LoPath, HiPath: string;
  out Img: TByteDyn): Boolean;

implementation

{ Read a whole file. False if it does not exist. }
function ReadFile(const Path: string; out Data: TByteDyn): Boolean;
var
  Fs: TFileStream;
  N: Int64;
begin
  Result := False;
  if not FileExists(Path) then
    Exit;
  Fs := TFileStream.Create(Path, fmOpenRead);
  try
    N := Fs.Size;
    SetLength(Data, N);
    if N > 0 then
      Fs.ReadBuffer(Data[0], N);
    Result := True;
  finally
    Fs.Free;
  end;
end;

function InterleaveBootRoms(const LoPath, HiPath: string;
  out Img: TByteDyn): Boolean;
var
  Hi, Lo: TByteDyn;
  I: LongWord;
begin
  Result := False;
  if not ReadFile(HiPath, Hi) then
    raise EMachineError.Create('boot EPROM not found: ' + HiPath);
  if not ReadFile(LoPath, Lo) then
    raise EMachineError.Create('boot EPROM not found: ' + LoPath);
  { Two chips supply the two halves of each word, so they must be the same
    size. }
  if Length(Hi) <> Length(Lo) then
    raise EMachineError.CreateFmt('boot EPROM pair size mismatch: %d vs %d',
      [Length(Lo), Length(Hi)]);
  SetLength(Img, Length(Hi) * 2);
  for I := 0 to LongWord(Length(Hi)) - 1 do
  begin
    Img[2 * I] := Hi[I];
    Img[2 * I + 1] := Lo[I];
  end;
  if Length(Img) <> ROM_WINDOW then
    raise EMachineError.CreateFmt(
      'boot EPROM pair must interleave to %x bytes, got %d',
      [ROM_WINDOW, Length(Img)]);
  Result := True;
end;

end.

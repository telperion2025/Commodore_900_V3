{$mode objfpc}{$H+}{$B+}
unit test_hd_persist;

{ Hard-disk working copy (c900p --persist / --restore / F2): TDrive marks
  itself dirty on a write, saves its bytes to a working copy, loads them
  back over a fresh image of the same size, refuses a different size,
  and never writes the original image file. }

interface

function RunHdPersist: Integer;

implementation

uses
  SysUtils, Classes, C900P.Hdc, z8001_kit;

procedure WriteFile(const Path: string; Size: Integer; Fill: Byte);
var
  Fs: TFileStream;
  Buf: array of Byte;
begin
  SetLength(Buf, Size);
  if Size > 0 then
    FillChar(Buf[0], Size, Fill);
  Fs := TFileStream.Create(Path, fmCreate);
  try
    if Size > 0 then
      Fs.WriteBuffer(Buf[0], Size);
  finally
    Fs.Free;
  end;
end;

function FileByte(const Path: string; Off: Integer): Integer;
var
  Fs: TFileStream;
  V: Byte;
begin
  Fs := TFileStream.Create(Path, fmOpenRead);
  try
    Fs.Position := Off;
    Fs.ReadBuffer(V, 1);
    Result := V;
  finally
    Fs.Free;
  end;
end;

function RunHdPersist: Integer;
var
  Dir, Img, Work, Odd: string;
  D, D2: TDrive;
  Blk: array of Byte;
  R: TByteArr;
begin
  ResetCounts;
  Dir := IncludeTrailingPathDelimiter(GetTempDir(False)) +
    'c900p-hdpersist-' + IntToStr(GetProcessID);
  ForceDirectories(Dir);
  Img := Dir + '/disk.bin';
  Work := Img + '.work';
  Odd := Dir + '/odd.bin';
  WriteFile(Img, 4 * 512, $00);
  WriteFile(Odd, 3 * 512, $77);

  D := TDrive.Create(Img, True);
  Check('fresh drive is clean', not D.Dirty);
  R := D.ReadBlocks(1, 1);
  Check('read does not dirty', not D.Dirty);
  SetLength(Blk, 512);
  FillChar(Blk[0], 512, $5A);
  D.WriteBlocks(2, Blk);
  Check('write dirties', D.Dirty);
  D.WriteBlocks(99, Blk);   { past the end: ignored }
  D.SaveContents(Work);
  Check('save clears dirty', not D.Dirty);
  Check('work copy has the write', FileExists(Work) and
    (FileByte(Work, 2 * 512) = $5A), '');
  Check('no .tmp left behind', not FileExists(Work + '.tmp'));
  Check('original image untouched', FileByte(Img, 2 * 512) = $00,
    IntToHex(FileByte(Img, 2 * 512), 2));

  D2 := TDrive.Create(Img, True);
  Check('new drive starts from the original', D2.ReadBlocks(2, 1)[0] = $00);
  Check('work copy loads over it', D2.LoadContents(Work));
  Check('loaded bytes are the saved ones', D2.ReadBlocks(2, 1)[0] = $5A);
  Check('loaded drive is clean', not D2.Dirty);
  Check('different size refused', not D2.LoadContents(Odd));
  Check('refusal leaves bytes alone', D2.ReadBlocks(2, 1)[0] = $5A);
  Check('missing file refused', not D2.LoadContents(Dir + '/none.bin'));

  D2.WriteBlocks(0, Blk);
  D2.SaveContents(Work);
  Check('second save replaces the work copy', FileByte(Work, 0) = $5A);

  D.Free;
  D2.Free;
  DeleteFile(Img);
  DeleteFile(Work);
  DeleteFile(Odd);
  RemoveDir(Dir);
  Result := Summary('hd-persist');
end;

end.

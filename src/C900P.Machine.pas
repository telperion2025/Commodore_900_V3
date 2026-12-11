{$mode objfpc}{$H+}{$B+}
unit C900P.Machine;

{ Machine assembly (spec 01 section 5.3; ports c900/machine.py
  make_machine). Attach order = bus dispatch precedence: specific
  standard-I/O devices first, the Z8010 SIO bank last (lowest
  precedence, claims only unclaimed ports). PDMAC doorbell at
  0x0500-0x05FF; video cards land in M7. With RomLo/RomHi given the
  interleaved boot image is installed via Board.reset.
}

interface

uses
  C900P.Cpu.K, C900P.Cpu, C900P.Bus, C900P.Board, C900P.Mmu, C900P.Cio,
  C900P.Scc, C900P.Hdc, C900P.Loader, C900P.Video.Lores, C900P.Video.Hires;

procedure MakeMachine(const Config: string; out C: TCore; out B: TBoard;
  const HdImage: string = ''; const FloppyImage: string = '';
  const RomLo: string = ''; const RomHi: string = '';
  RamKb: Integer = 1024);

implementation

procedure MakeMachine(const Config: string; out C: TCore; out B: TBoard;
  const HdImage: string = ''; const FloppyImage: string = '';
  const RomLo: string = ''; const RomHi: string = '';
  RamKb: Integer = 1024);
var
  Serial: TSccConsole;
  Hdc: THardDiskController;
  CioU78, CioU66: TZ8036CIO;
  Aux: TSccConsole;
  Mmu: TZ8010;
  Base: LongWord;
  AuxBases: array of LongWord;
  Img: TByteDyn;
  Lores: TLoresConsole;
  Hires: THiResConsole;
begin
  C := TCore.Create;
  B := TBoard.Create(C, TBus.Create);
  Serial := TSccConsole.Create(SCC_BASE);
  B.Attach($0100, $017F, Serial);
  Hdc := THardDiskController.Create(HdImage, FloppyImage);
  Hdc.Cpu := C;
  B.Attach(PDMAC_PORT, PDMAC_PORT_HI, Hdc);
  B.Hdc := Hdc;
  CioU78 := TZ8036CIO.Create('CIO_U78', True);
  CioU66 := TZ8036CIO.Create('CIO_U66', False);
  B.Attach(CIO1_LO, CIO1_HI, CioU78);
  B.Attach($0080, $00F7, CioU66);
  B.Attach($00FD, $00FF, CioU66);
  B.Keyboard := CioU78;
  if (Config = 'hires') or (Config = 'server') then
  begin
    SetLength(AuxBases, 2);
    AuxBases[0] := $0300;
    AuxBases[1] := $0380;
  end
  else if Config = 'lores' then
  begin
    SetLength(AuxBases, 4);
    AuxBases[0] := $0300;
    AuxBases[1] := $0380;
    AuxBases[2] := $0600;
    AuxBases[3] := $0680;
  end
  else
    SetLength(AuxBases, 0);
  SetLength(B.AuxSccs, 0);
  for Base in AuxBases do
  begin
    Aux := TSccConsole.Create(Base);
    if (Base and $80) <> 0 then
    begin
      B.Attach(Base, Base + $77, Aux);
      B.Attach(Base + $79, Base + $7B, Aux);
      B.Attach(Base + $7D, Base + $7F, Aux);
    end
    else
      B.Attach(Base, Base + $7F, Aux);
    SetLength(B.AuxSccs, Length(B.AuxSccs) + 1);
    B.AuxSccs[High(B.AuxSccs)] := Aux;
  end;
  B.SccConsole := Serial;
  B.Video := nil;
  if (RomLo <> '') and (RomHi <> '') then
    InterleaveBootRoms(RomLo, RomHi, Img)
  else
    SetLength(Img, 0);
  if Config = 'lores' then
  begin
    Lores := TLoresConsole.Create;
    B.Attach(LORES_REG_PORT, LORES_STROBE_PORT, Lores);
    B.AttachMemory(LORES_VRAM_BASE, LORES_VRAM_BASE + LORES_VRAM_SIZE,
      Lores.Vram, LORES_VRAM_SIZE);
    B.Video := Lores;
  end
  else if Config = 'hires' then
  begin
    Hires := THiResConsole.Create;
    if Length(Img) > 0 then
      try
        Hires.LoadChargen(Img);
      except
        on EMachineError do
        begin
          { the boot image carries no glyph records at all (neither the
            Commodore chargen at 0x45FE nor a font of its own, such as
            the synthetic ROM's). The card itself needs none: the
            templates only feed the ROM-console text decoder, which is
            then unavailable; the kernel-font decoder is unaffected. }
          FillChar(Hires.TemplateValid, SizeOf(Hires.TemplateValid), 0);
          SetLength(Hires.Rev, 0);
        end;
      end;
    B.AttachMemory(HIRES_VRAM_BASE, HIRES_VRAM_BASE + HIRES_VRAM_SIZE,
      Hires.Vram, HIRES_VRAM_SIZE);
    B.Video := Hires;
  end;
  Mmu := TZ8010.Create;
  B.AttachMmu(Mmu, $FC, 'MMU_U2');
  B.AttachMmu(Mmu, $F8, 'MMU_U2');
  if Length(Img) > 0 then
    B.Reset(Img, RamKb);
end;

end.

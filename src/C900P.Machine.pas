{$mode objfpc}{$H+}{$B+}
unit C900P.Machine;

{ Machine assembly (spec 01 section 5.3; ports c900/machine.py
  make_machine). Attach order = bus dispatch precedence: specific
  standard-I/O devices first, the Z8010 SIO bank last (lowest
  precedence, claims only unclaimed ports). M3 subset: console SCC,
  CIO1/CIO2 (CIO2 around the MMU port-lows), Aux SCCs per config, one
  Z8010 at both SIO port-lows. PDMAC (M4), video cards (M7) and the
  reset/ROM image are added by later milestones.
}

interface

uses
  C900P.Cpu.K, C900P.Cpu, C900P.Bus, C900P.Board, C900P.Mmu, C900P.Cio,
  C900P.Scc;

procedure MakeMachine(const Config: string; out C: TCore; out B: TBoard);

implementation

procedure MakeMachine(const Config: string; out C: TCore; out B: TBoard);
var
  Serial: TSccConsole;
  CioU78, CioU66: TZ8036CIO;
  Aux: TSccConsole;
  Mmu: TZ8010;
  Base: LongWord;
  AuxBases: array of LongWord;
begin
  C := TCore.Create;
  B := TBoard.Create(C, TBus.Create);
  Serial := TSccConsole.Create(SCC_BASE);
  B.Attach($0100, $017F, Serial);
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
  Mmu := TZ8010.Create;
  B.AttachMmu(Mmu, $FC, 'MMU_U2');
  B.AttachMmu(Mmu, $F8, 'MMU_U2');
end;

end.

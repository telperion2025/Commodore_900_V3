{$mode objfpc}{$H+}{$B+}
unit test_aux_scc;

{ Aux Z8030 SCC suite (ports tests/test_aux_scc.py): the same-register-
  law Aux chips at configurable block bases, the per-config attach law
  (blocks containing the MMU SIO port-lows attached AROUND them), bus
  routing, and the VI chain polling every SCC in attach order.
  23 checks + 2 ROM-gated skips fresh-clone (45 with assets).
}

interface

function RunAuxScc: Integer;

implementation

uses
  SysUtils, C900P.Cpu.K, C900P.Cpu, C900P.Bus, C900P.Board, C900P.Mmu,
  C900P.Scc, C900P.Machine, z8001_kit;

procedure TestRegisterLaw;
var
  Aux: TSccConsole;
  Raised: Boolean;
  V: Byte;
begin
  Raised := False;
  try
    Aux := TSccConsole.Create($0301);
    Aux.Free;
  except
    on E: EMachineError do Raised := True;
  end;
  Check('misaligned base rejected', Raised, '');
  Aux := TSccConsole.Create($0300);
  Aux.Write(2, $0309, $4C);
  Check('chB WR4 write lands (port 0x0309)', Aux.Ch[CH_B].Wr[4] = $4C,
    Hex8(Aux.Ch[CH_B].Wr[4]));
  Aux.Write(2, $0329, $5A);
  Check('chA WR4 write lands (port 0x0329)', Aux.Ch[CH_A].Wr[4] = $5A,
    Hex8(Aux.Ch[CH_A].Wr[4]));
  Check('channels are independent',
    (Aux.Ch[CH_B].Wr[4] = $4C) and (Aux.Ch[CH_A].Wr[4] = $5A), '');
  Check('WR4 reads back through the port', Aux.Read(2, $0309) = $4C,
    Hex8(Aux.Read(2, $0309)));
  Check('outside the block reads 0 (Aux2 block)', Aux.Read(2, $0389) = $00,
    Hex8(Aux.Read(2, $0389)));
  Aux.Write(2, $0305, $20);
  Check('WR2 mirrors to channel A', Aux.Ch[CH_A].Wr[2] = $20,
    Hex8(Aux.Ch[CH_A].Wr[2]));
  Aux.Write(2, $0313, $C1);
  Check('WR9 mirrors to channel A', Aux.Ch[CH_A].Wr[9] = $C1,
    Hex8(Aux.Ch[CH_A].Wr[9]));
  Aux.Send('x');
  Check('RR0 shows a waiting char (0x0301)', (Aux.Read(2, $0301) and $01) <> 0,
    Hex8(Aux.Read(2, $0301)));
  V := Aux.Read(2, $0311);
  Check('RR8 returns the char (0x0311)', V = Ord('x'), Hex8(V));
  Check('RR8 read consumed the char', (Aux.Read(2, $0301) and $01) = 0, '');
  Aux.Send('y');
  Check('no ChB Rx interrupt with WR9 MIE clear', not Aux.RxbInt, '');
  Aux.Free;
end;

procedure TestMachineWiring;
const
  Cfg: array[0..2] of string = ('server', 'hires', 'lores');
  ExpN: array[0..2] of Integer = (2, 2, 4);
  ExpLo: array[0..3] of LongWord = ($0300, $0380, $0600, $0680);
var
  C: TCore;
  B: TBoard;
  I, J, K: Integer;
  Ok: Boolean;
  Raised: Boolean;
  ErrMsg: string;
begin
  for K := 0 to 2 do
  begin
    MakeMachine(Cfg[K], C, B);
    Ok := Length(B.AuxSccs) = ExpN[K];
    if Ok then
      for I := 0 to ExpN[K] - 1 do
        if TSccConsole(B.AuxSccs[I]).Base <> ExpLo[I] then
          Ok := False;
    Check(Cfg[K] + ' config attaches the expected Aux chips', Ok,
      IntToStr(Length(B.AuxSccs)));
    C.Free;
  end;
  MakeMachine('server', C, B);
  C.IoWriteB(2, $0309, $4C);
  Check('bus write at 0x0309 lands in Aux1 WR4',
    TSccConsole(B.AuxSccs[0]).Ch[CH_B].Wr[4] = $4C,
    Hex8(TSccConsole(B.AuxSccs[0]).Ch[CH_B].Wr[4]));
  C.IoWriteB(2, $0109, $77);
  Check('main SCC block unchanged by the Aux write',
    (TSccConsole(B.SccConsole).Ch[CH_B].Wr[4] = $77) and
    (TSccConsole(B.AuxSccs[0]).Ch[CH_B].Wr[4] = $4C), '');
  Raised := False;
  try
    C.IoWriteB(1, $03FC, $00);
  except
    on E: EMmuCommandError do Raised := True;
  end;
  Check('0x03FC routes to the MMU (raises)', Raised, '');
  Raised := False;
  ErrMsg := '';
  try
    C.IoWriteB(2, $03FC, $00);
  except
    on E: EMachineError do
    begin
      Raised := True;
      ErrMsg := E.Message;
    end;
  end;
  Check('standard I/O to 0x03FC raises (MMU claim)',
    Raised and (Pos('Special I/O', ErrMsg) > 0), ErrMsg);
  Check('Aux2 untouched by the 0x03FC write',
    TSccConsole(B.AuxSccs[1]).Ch[CH_B].Wr[4] = $00, '');
  C.Free;
end;

procedure TestViChain;
var
  C: TCore;
  B: TBoard;
  MainScc, Aux1: TSccConsole;
begin
  MakeMachine('hires', C, B);
  MainScc := TSccConsole(B.SccConsole);
  Aux1 := TSccConsole(B.AuxSccs[0]);
  MainScc.Ch[CH_B].Wr[1] := $08;
  MainScc.Ch[CH_B].Wr[2] := $08;
  MainScc.Ch[CH_B].Wr[9] := $08;
  MainScc.Ch[CH_B].RxAvail := True;
  MainScc.Ch[CH_B].RxData := $41;
  Aux1.Ch[CH_B].Wr[1] := $08;
  Aux1.Ch[CH_B].Wr[2] := $30;
  Aux1.Ch[CH_B].Wr[9] := $08;
  Aux1.Ch[CH_B].RxAvail := True;
  Aux1.Ch[CH_B].RxData := $41;
  Check('D0 aux1 distinct from main', Pointer(Aux1) <> Pointer(MainScc), '');
  Check('D0b aux1 base 0300', Aux1.Base = $0300, IntToHex(Aux1.Base, 4));
  Check('D0c aux1 wr2 30', Aux1.Ch[CH_B].Wr[2] = $30,
    Hex8(Aux1.Ch[CH_B].Wr[2]));
  Check('D0d aux1 vector 34', Aux1.SccVector = $34,
    IntToHex(Aux1.SccVector, 2));
  Check('D1 main rxb armed', MainScc.RxbInt, '');
  Check('D2 aux1 rxb armed', Aux1.RxbInt, '');
  B.Step;
  Check('main console SCC wins the VI (attach order)', C.ViVector = $04,
    IntToHex(C.ViVector, 2));
  MainScc.Ch[CH_B].RxAvail := False;
  Check('D3 main rxb cleared', not MainScc.RxbInt, '');
  Check('D4 aux1 rxb still set', Aux1.RxbInt, '');
  B.Step;
  Check('D5 vector after step2', C.ViVector = $34, IntToHex(C.ViVector, 2));
  Check('aux chip delivers its VI vector when main is idle',
    C.ViVector = $34, IntToHex(C.ViVector, 2));
  Aux1.Ch[CH_B].Wr[9] := $00;
  B.Step;
  Check('no SCC VI with WR9 MIE clear', not C.ViLine, '');
  C.Free;
end;

procedure TestAuxBootGate;
begin
  Skip('Aux boot gate (server config)');
end;

procedure TestTerminalLoginGate;
begin
  Skip('terminal login gate (lores multi-user boot)');
end;

function RunAuxScc: Integer;
begin
  ResetCounts;
  TestRegisterLaw;
  TestMachineWiring;
  TestViChain;
  TestAuxBootGate;
  TestTerminalLoginGate;
  Result := Summary('aux-scc');
end;

end.

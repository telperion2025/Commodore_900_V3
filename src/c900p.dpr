{$mode objfpc}{$H+}
program c900p;

{ Command-line entry point (spec 01 section 4, ports c900/cli.py).
  M0 skeleton: banner + memory-law constants only; machine assembly
  lands in M4.
}

uses
  SysUtils,
  C900P.Cpu in 'C900P.Cpu.pas',
  C900P.Bus in 'C900P.Bus.pas';

begin
  WriteLn('c900p - Commodore 900 Free Pascal port (M0 skeleton)');
  WriteLn('physical memory: ', MEM_SIZE, ' bytes; ROM window $0000-$',
    IntToHex(ROM_WINDOW - 1, 4));
  WriteLn('cpu clock (metadata): ', CPU_CLOCK_HZ, ' Hz');
end.

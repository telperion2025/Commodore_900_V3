{$mode objfpc}{$H+}{$B+}
program c900p;

{ Command-line entry point (spec 01 section 4, ports c900/cli.py).
  M1: banner + memory-law constants; machine assembly lands in M4.
}

uses
  SysUtils,
  C900P.Cpu.K in 'C900P.Cpu.K.pas',
  C900P.Cpu in 'C900P.Cpu.pas';

begin
  WriteLn('c900p - Commodore 900 Free Pascal port (M1 core in progress)');
  WriteLn('physical memory: ', MEM_SIZE, ' bytes; ROM window $0000-$',
    IntToHex(ROM_WINDOW - 1, 4));
  WriteLn('cpu clock (metadata): ', CPU_CLOCK_HZ, ' Hz');
end.

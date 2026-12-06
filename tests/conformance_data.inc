{ Conformance vectors ported as DATA from the Python oracle
  tests/test_z8001_conformance.py @ 0c58b81 (test_alu_reg cases 1-4).
  Op words hand-assembled with the suite's asm() (MAME handler names);
  expected values are the Python checks verbatim. Assertions are wired
  in M1 - at M0 this data is the gate payload only.
}
type
  TConfVector = record
    VName: string[40];
    OpWord: Word;        { assembled word1 }
    SReg, DReg: Byte;    { ssss / dddd nibble operands }
    SVal, DVal: Word;    { initial rw[s], rw[d] (byte cases use rb) }
    ExpVal: Word;        { expected result register value }
    ExpFlagMask: Word;   { FCW bits the check reads }
    ExpFlagVal: Word;    { required FCW bit pattern within the mask }
  end;

const
  ConfVectors: array[0..3] of TConfVector = (
    (VName: 'add rd,rs';        OpWord: $8135; SReg: 3; DReg: 5;
     SVal: $1234; DVal: $0002; ExpVal: $1236; ExpFlagMask: 0; ExpFlagVal: 0),
    (VName: 'addb rbd,rbs C';   OpWord: $8019; SReg: 1; DReg: 9;
     SVal: $F0;   DVal: $10;   ExpVal: $00;   ExpFlagMask: F_C; ExpFlagVal: F_C),
    (VName: 'sub rd,rs C';      OpWord: $8334; SReg: 3; DReg: 4;
     SVal: $0007; DVal: $0005; ExpVal: $FFFE; ExpFlagMask: F_C; ExpFlagVal: F_C),
    (VName: 'adc rd,rs PV';     OpWord: $B334; SReg: 3; DReg: 4;
     SVal: $7FFF; DVal: $0001; ExpVal: $8000; ExpFlagMask: F_PV; ExpFlagVal: F_PV)
  );

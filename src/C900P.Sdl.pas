{$mode objfpc}{$H+}{$B+}
unit C900P.Sdl;

{ Minimal hand binding of libSDL2 for the monitor window in
  --interactive (built only with USE_SDL=1 / -dHAS_SDL).

  The window shows a 1 bpp framebuffer as monochrome: the hi-res card's
  1024x800 bitmap, or the lo-res text screen rasterised by c900p.  Keys:
  printable characters arrive as SDL_TEXTINPUT (so Shift, capitals and
  symbols come from the host layout); Return, Backspace, Tab, Esc and
  Ctrl+letter arrive as SDL_KEYDOWN.  F1 cycles the floppy medium;
  F2 (pressed twice) restores the hard disk and reboots; Ctrl-] or closing the window quits.

  SDL_Event is a 56-byte union (SDL2 SDL_events.h); it is read here from
  a 64-byte buffer at the documented offsets rather than declared as a
  partial record, so SDL_PollEvent can never write past it:
    type        Uint32 @0
    key.keysym  scancode Int32 @16, sym Int32 @20, mod Uint16 @24
    text.text   char[32] @12 (UTF-8, NUL-terminated) }

interface

uses
  SysUtils, Math, C900P.LoresFont;

type
  TSdlWindow = class
  private
    FWin, FRen, FTex: Pointer;
    FW, FH: Integer;
    FBuf: PByte;            { RGB24 staging buffer, W*H*3 }
    FKeys: string;          { host chars collected by Poll }
    FTitle: string;         { the window's own title }
    FNoteUntil: QWord;      { tick when a ShowNote title reverts; 0 = none }
    FPrev: PByte;           { the last framebuffer presented (skip repeats) }
    FPrevLen: Integer;
    FMenuText, FDiagText: string;
    FOverlayChanged: Boolean;
    FDropText: Boolean;     { a Cmd+key was seen: drop its TEXTINPUT }
    FInvert: Boolean;
    FHeldSym: LongInt;      { --game-keys: the key held down, 0 = none }
    FCaptureHeld: Boolean;  { its TEXTINPUT is the text it repeats }
    FCursorShown: Boolean;
    procedure SetInvert(V: Boolean);
    procedure DrawBox(const Text: string; Center: Boolean);
  public
    { F2 presses seen by the last Poll (restore the hard disk, reboot) }
    RestorePresses: Integer;
    { F10 or Cmd-E presses seen by the last Poll (the emulator menu) }
    MenuPresses: Integer;
    { mouse motion (pixels, +X right, +Y down) since the last Poll, and
      the buttons now held (bit 0 left, 1 middle, 2 right) }
    MouseDX, MouseDY: Integer;
    MouseButtons: Integer;
    MouseSeen: Boolean;     { any mouse event since the window opened }
    { what the arrow keys type: up, down, left, right (default the
      VT100 cursor-key sequences ESC [ A..D) }
    ArrowKeys: array[0..3] of string;
    { GameKeys: the host's own key repeat is ignored (its first repeat
      waits about half a second, which stutters a held move); HeldText
      is what the key now held types, from HeldSince, for c900p to
      repeat at a steady rate.  '' = no key held. }
    GameKeys: Boolean;
    HeldText: string;
    HeldSince: QWord;
    { the host pointer's position in framebuffer pixels (absolute) }
    MouseX, MouseY: Integer;
    { show the 1 bpp screen inverted (white text on black for a shell) }
    property Invert: Boolean read FInvert write SetInvert;
    { show or hide the host's own pointer over the window (hidden while
      the guest draws its own, as GEM does) }
    procedure ShowHostCursor(Show: Boolean);
    { Text boxes drawn over the screen (lines split by #10; '' = none):
      the menu in the middle, the diagnostics at the top right. }
    procedure SetOverlays(const MenuText, DiagText: string);
    { AW x AH is the framebuffer (texture) size; the window is Scale
      times that, scaled by the renderer. }
    constructor Create(AW, AH: Integer; const Title: string;
      Scale: Integer = 1);
    destructor Destroy; override;
    { Blit a 1 bpp framebuffer (MSB = leftmost pixel, PitchBytes per
      row) into the window. }
    function Present1bpp(Vram: PByte; PitchBytes: Integer): Boolean;
    { Drain all pending events.  Keys typed since the last call are
      returned in Keys, in order; DoSwap counts F1 presses; DoQuit is set
      when the window was closed. }
    procedure Poll(out Keys: string; out DoSwap: Integer;
      out DoQuit: Boolean);
    { Show a short message in the title bar for a few seconds (c900p
      --app has no terminal for its notes). }
    procedure ShowNote(const Msg: string);
  end;

implementation

{ external 'SDL2' alone does not add -lSDL2 on Darwin (undefined _SDL_*
  at link); ask for the library explicitly. }
{$linklib SDL2}

const
  SDL_INIT_VIDEO = $00000020;
  SDL_WINDOWPOS_CENTERED = $2FFF0000;
  SDL_WINDOW_SHOWN = $00000004;
  SDL_PIXELFORMAT_RGB24 = $17101803;
  SDL_TEXTUREACCESS_STREAMING = 1;

  SDL_QUIT_EV = $100;
  SDL_KEYDOWN = $300;
  SDL_KEYUP = $301;
  SDL_WINDOWEVENT = $200;
  SDL_WINDOWEVENT_FOCUS_LOST = 13;
  SDL_TEXTINPUT = $303;
  SDL_MOUSEMOTION = $400;
  SDL_MOUSEBUTTONDOWN = $401;
  SDL_MOUSEBUTTONUP = $402;
  SDLK_F10 = $40000043;
  KMOD_GUI = $0C00;

  SDLK_RETURN = $0D;
  SDLK_BACKSPACE = $08;
  SDLK_TAB = $09;
  SDLK_ESCAPE = $1B;
  SDLK_KP_ENTER = $40000058;
  SDLK_F1 = $4000003A;
  SDLK_F2 = $4000003B;
  SDLK_RIGHT = $4000004F;
  SDLK_LEFT = $40000050;
  SDLK_DOWN = $40000051;
  SDLK_UP = $40000052;
  KMOD_CTRL = $00C0;

  EV_SIZE = 64;   { >= sizeof(SDL_Event) = 56 }

type
  TEvBuf = array[0..EV_SIZE - 1] of Byte;

function SDL_Init(Flags: LongWord): LongInt; cdecl; external 'SDL2';
procedure SDL_Quit; cdecl; external 'SDL2';
function SDL_GetError: PAnsiChar; cdecl; external 'SDL2';
function SDL_CreateWindow(Title: PAnsiChar; X, Y, W, H: LongInt;
  Flags: LongWord): Pointer; cdecl; external 'SDL2';
procedure SDL_DestroyWindow(W: Pointer); cdecl; external 'SDL2';
function SDL_CreateRenderer(W: Pointer; Index: LongInt;
  Flags: LongWord): Pointer; cdecl; external 'SDL2';
procedure SDL_DestroyRenderer(R: Pointer); cdecl; external 'SDL2';
function SDL_CreateTexture(R: Pointer; Format: LongWord;
  Access, W, H: LongInt): Pointer; cdecl; external 'SDL2';
procedure SDL_DestroyTexture(T: Pointer); cdecl; external 'SDL2';
function SDL_UpdateTexture(T: Pointer; Rect: Pointer; Pixels: Pointer;
  Pitch: LongInt): LongInt; cdecl; external 'SDL2';
function SDL_RenderClear(R: Pointer): LongInt; cdecl; external 'SDL2';
function SDL_RenderCopy(R, T: Pointer; Src, Dst: Pointer): LongInt; cdecl;
  external 'SDL2';
procedure SDL_RenderPresent(R: Pointer); cdecl; external 'SDL2';
function SDL_PollEvent(Ev: Pointer): LongInt; cdecl; external 'SDL2';
procedure SDL_StartTextInput; cdecl; external 'SDL2';
procedure SDL_SetWindowTitle(W: Pointer; Title: PAnsiChar); cdecl;
  external 'SDL2';
function SDL_ShowCursor(Toggle: LongInt): LongInt; cdecl; external 'SDL2';
procedure SDL_GetWindowSize(W: Pointer; out AW, AH: LongInt); cdecl;
  external 'SDL2';

function U32(const B: TEvBuf; Off: Integer): LongWord;
begin
  Move(B[Off], Result, 4);
end;

function U16(const B: TEvBuf; Off: Integer): Word;
begin
  Move(B[Off], Result, 2);
end;

procedure SdlFail(const What: string);
begin
  raise Exception.Create(What + ' failed: ' + string(SDL_GetError));
end;

constructor TSdlWindow.Create(AW, AH: Integer; const Title: string;
  Scale: Integer);
begin
  inherited Create;
  FW := AW;
  FH := AH;
  FTitle := Title;
  FNoteUntil := 0;
  { FPC unmasks FPU exceptions; SDL's video and GL drivers expect the C
    default (all masked) and trap otherwise (seen: EInvalidOp inside
    SDL_CreateRenderer under Mesa). }
  SetExceptionMask([exInvalidOp, exDenormalized, exZeroDivide, exOverflow,
    exUnderflow, exPrecision]);
  if SDL_Init(SDL_INIT_VIDEO) <> 0 then
    SdlFail('SDL_Init');
  FWin := SDL_CreateWindow(PAnsiChar(AnsiString(Title)),
    SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED, FW * Scale, FH * Scale,
    SDL_WINDOW_SHOWN);
  if FWin = nil then
    SdlFail('SDL_CreateWindow');
  FRen := SDL_CreateRenderer(FWin, -1, 0);
  if FRen = nil then
    SdlFail('SDL_CreateRenderer');
  FTex := SDL_CreateTexture(FRen, SDL_PIXELFORMAT_RGB24,
    SDL_TEXTUREACCESS_STREAMING, FW, FH);
  if FTex = nil then
    SdlFail('SDL_CreateTexture');
  GetMem(FBuf, FW * FH * 3);
  FCursorShown := True;
  ArrowKeys[0] := #27'[A';
  ArrowKeys[1] := #27'[B';
  ArrowKeys[2] := #27'[D';
  ArrowKeys[3] := #27'[C';
  MouseX := FW div 2;
  MouseY := FH div 2;
  SDL_StartTextInput;
end;

destructor TSdlWindow.Destroy;
begin
  if FBuf <> nil then
    FreeMem(FBuf);
  if FPrev <> nil then
    FreeMem(FPrev);
  if FTex <> nil then
    SDL_DestroyTexture(FTex);
  if FRen <> nil then
    SDL_DestroyRenderer(FRen);
  if FWin <> nil then
    SDL_DestroyWindow(FWin);
  SDL_Quit;
  inherited Destroy;
end;

var
  { one framebuffer byte -> its 8 pixels as RGB24 (white = set bit) }
  Expand, ExpandInv: array[Byte, 0..23] of Byte;

procedure InitExpand;
var
  B, P: Integer;
  V: Byte;
begin
  for B := 0 to 255 do
    for P := 0 to 7 do
    begin
      if ((B shr (7 - P)) and 1) <> 0 then
        V := 255
      else
        V := 0;
      Expand[B, P * 3] := V;
      Expand[B, P * 3 + 1] := V;
      Expand[B, P * 3 + 2] := V;
      ExpandInv[B, P * 3] := 255 - V;
      ExpandInv[B, P * 3 + 1] := 255 - V;
      ExpandInv[B, P * 3 + 2] := 255 - V;
    end;
end;

function TSdlWindow.Present1bpp(Vram: PByte; PitchBytes: Integer): Boolean;
var
  X, Y, Len, RowBytes: Integer;
  Row: PByte;
  Dst: PByte;
  Full: Boolean;
begin
  Result := False;
  if Vram = nil then
    Exit;
  { an unchanged screen (most frames of a text game) costs one compare }
  Len := FH * PitchBytes;
  if (FPrev <> nil) and (FPrevLen = Len) and not FOverlayChanged then
    if CompareMem(FPrev, Vram, Len) then   { nested: $B+ }
      Exit;
  { a game usually changes a part of the screen: expand only the rows
    that differ from the last frame shown (all of them after a size,
    colour or overlay change) }
  Full := FOverlayChanged or (FPrevLen <> Len) or (FPrev = nil);
  FOverlayChanged := False;
  Result := True;
  if FPrevLen <> Len then
  begin
    if FPrev <> nil then
      FreeMem(FPrev);
    GetMem(FPrev, Len);
    FPrevLen := Len;
  end;
  RowBytes := FW div 8;
  for Y := 0 to FH - 1 do
  begin
    Row := Vram + Y * PitchBytes;
    if not Full then
      if CompareMem(FPrev + Y * PitchBytes, Row, RowBytes) then
        Continue;
    Dst := FBuf + Y * FW * 3;
    if FInvert then
      for X := 0 to RowBytes - 1 do
      begin
        Move(ExpandInv[Row[X], 0], Dst^, 24);
        Inc(Dst, 24);
      end
    else
      for X := 0 to RowBytes - 1 do
      begin
        Move(Expand[Row[X], 0], Dst^, 24);
        Inc(Dst, 24);
      end;
  end;
  Move(Vram^, FPrev^, Len);
  if FDiagText <> '' then
    DrawBox(FDiagText, False);
  if FMenuText <> '' then
    DrawBox(FMenuText, True);
  SDL_UpdateTexture(FTex, nil, FBuf, FW * 3);
  SDL_RenderClear(FRen);
  SDL_RenderCopy(FRen, FTex, nil, nil);
  SDL_RenderPresent(FRen);
end;

procedure TSdlWindow.Poll(out Keys: string; out DoSwap: Integer;
  out DoQuit: Boolean);
var
  Ev: TEvBuf;
  Sym: LongInt;
  Md: Word;
  I: Integer;
  Ww, Wh: LongInt;
begin
  if (FNoteUntil <> 0) and (GetTickCount64 >= FNoteUntil) then
  begin
    FNoteUntil := 0;
    SDL_SetWindowTitle(FWin, PAnsiChar(AnsiString(FTitle)));
  end;
  FKeys := '';
  DoSwap := 0;
  RestorePresses := 0;
  MenuPresses := 0;
  MouseDX := 0;
  MouseDY := 0;
  FDropText := False;
  DoQuit := False;
  FillChar(Ev, SizeOf(Ev), 0);
  while SDL_PollEvent(@Ev[0]) <> 0 do
  begin
    case U32(Ev, 0) of
      SDL_QUIT_EV:
        DoQuit := True;
      SDL_WINDOWEVENT:
        if Ev[12] = SDL_WINDOWEVENT_FOCUS_LOST then
        begin
          HeldText := '';   { its key-up goes to another window }
          FHeldSym := 0;
        end;
      SDL_KEYUP:
        if LongInt(U32(Ev, 20)) = FHeldSym then
        begin
          HeldText := '';
          FHeldSym := 0;
        end;
      SDL_MOUSEMOTION:
        begin
          Inc(MouseDX, LongInt(U32(Ev, 28)));
          Inc(MouseDY, LongInt(U32(Ev, 32)));
          { window points -> framebuffer pixels (the window may be
            scaled, and a Retina screen reports points, not pixels) }
          SDL_GetWindowSize(FWin, Ww, Wh);
          if (Ww > 0) and (Wh > 0) then
          begin
            MouseX := EnsureRange(LongInt(U32(Ev, 20)) * FW div Ww, 0, FW - 1);
            MouseY := EnsureRange(LongInt(U32(Ev, 24)) * FH div Wh, 0, FH - 1);
          end;
          MouseSeen := True;
        end;
      SDL_MOUSEBUTTONDOWN, SDL_MOUSEBUTTONUP:
        begin
          { SDL buttons: 1 left, 2 middle, 3 right }
          I := Ev[16];
          if (I >= 1) and (I <= 3) then
          begin
            if U32(Ev, 0) = SDL_MOUSEBUTTONDOWN then
              MouseButtons := MouseButtons or (1 shl (I - 1))
            else
              MouseButtons := MouseButtons and not (1 shl (I - 1));
          end;
          MouseSeen := True;
        end;
      SDL_TEXTINPUT:
        if FDropText then
          FDropText := False
        else
        begin
          if FCaptureHeld then
          begin
            FCaptureHeld := False;
            HeldText := '';
            I := 12;
            while (I < 44) and (Ev[I] <> 0) and (Ev[I] < $80) do
            begin
              HeldText := HeldText + Chr(Ev[I]);
              Inc(I);
            end;
          end;
          { ASCII only; multi-byte UTF-8 has no C900 key }
          I := 12;
          while I < 12 + 32 do
          begin
            if Ev[I] = 0 then
              Break;
            if Ev[I] < $80 then
              FKeys := FKeys + Chr(Ev[I]);
            Inc(I);
          end;
        end;
      SDL_KEYDOWN:
        begin
          Sym := LongInt(U32(Ev, 20));
          Md := U16(Ev, 24);
          if GameKeys and (Ev[13] <> 0) then
          begin
            { a host repeat: c900p repeats the held key itself }
            FDropText := True;
            Continue;
          end;
          if GameKeys and ((Md and (KMOD_GUI or KMOD_CTRL)) = 0) then
          begin
            FHeldSym := Sym;
            HeldSince := GetTickCount64;
            HeldText := '';
            FCaptureHeld := True;
            if Sym = SDLK_UP then
              HeldText := ArrowKeys[0]
            else if Sym = SDLK_DOWN then
              HeldText := ArrowKeys[1]
            else if Sym = SDLK_LEFT then
              HeldText := ArrowKeys[2]
            else if Sym = SDLK_RIGHT then
              HeldText := ArrowKeys[3];
            if HeldText <> '' then
              FCaptureHeld := False;
          end;
          if (Sym = SDLK_F10) or
             (((Md and KMOD_GUI) <> 0) and (Sym = Ord('e'))) then
          begin
            Inc(MenuPresses);
            FDropText := (Md and KMOD_GUI) <> 0;
          end
          else if (Md and KMOD_GUI) <> 0 then
            FDropText := True   { other Cmd keys are the host's, not typing }
          else if Sym = SDLK_F1 then
            Inc(DoSwap)
          else if Sym = SDLK_F2 then
            Inc(RestorePresses)
          else if (Sym = SDLK_RETURN) or (Sym = SDLK_KP_ENTER) then
            FKeys := FKeys + #13
          else if Sym = SDLK_BACKSPACE then
            FKeys := FKeys + #8
          else if Sym = SDLK_TAB then
            FKeys := FKeys + #9
          else if Sym = SDLK_ESCAPE then
            FKeys := FKeys + #27
          else if Sym = SDLK_UP then
            FKeys := FKeys + ArrowKeys[0]
          else if Sym = SDLK_DOWN then
            FKeys := FKeys + ArrowKeys[1]
          else if Sym = SDLK_LEFT then
            FKeys := FKeys + ArrowKeys[2]
          else if Sym = SDLK_RIGHT then
            FKeys := FKeys + ArrowKeys[3]
          else if ((Md and KMOD_CTRL) <> 0) and (Sym = Ord(']')) then
            DoQuit := True   { Ctrl-], the terminal's quit key, here too }
          else if (Md and KMOD_CTRL) <> 0 then
          begin
            { Ctrl+letter makes no TEXTINPUT; send the control code }
            if (Sym >= Ord('a')) and (Sym <= Ord('z')) then
              FKeys := FKeys + Chr(Sym - Ord('a') + 1);
          end;
        end;
    end;
    FillChar(Ev, SizeOf(Ev), 0);
  end;
  Keys := FKeys;
end;

procedure TSdlWindow.SetOverlays(const MenuText, DiagText: string);
begin
  if (MenuText <> FMenuText) or (DiagText <> FDiagText) then
  begin
    FMenuText := MenuText;
    FDiagText := DiagText;
    FOverlayChanged := True;
  end;
end;

{ A box of 8x16 text (white on black, white border) drawn into the RGB
  staging buffer: centred, or at the top right. }
procedure TSdlWindow.DrawBox(const Text: string; Center: Boolean);
var
  Lines: array of string;
  I, L, Cols, BW, BH, X0, Y0, X, Y, Gx, Gy, C: Integer;
  Bits: Byte;
  P: PByte;
  S: string;

  procedure Px(AX, AY: Integer; V: Byte);
  begin
    if (AX < 0) or (AY < 0) or (AX >= FW) or (AY >= FH) then
      Exit;
    P := FBuf + (AY * FW + AX) * 3;
    P[0] := V;
    P[1] := V;
    P[2] := V;
  end;

begin
  SetLength(Lines, 0);
  S := Text;
  repeat
    I := Pos(#10, S);
    SetLength(Lines, Length(Lines) + 1);
    if I > 0 then
    begin
      Lines[High(Lines)] := Copy(S, 1, I - 1);
      Delete(S, 1, I);
    end
    else
    begin
      Lines[High(Lines)] := S;
      S := '';
    end;
  until S = '';
  Cols := 0;
  for L := 0 to High(Lines) do
    Cols := Max(Cols, Length(Lines[L]));
  BW := Cols * LORES_FONT_W + 16;
  BH := Length(Lines) * LORES_FONT_H + 12;
  if Center then
  begin
    X0 := Max(0, (FW - BW) div 2);
    Y0 := Max(0, (FH - BH) div 2);
  end
  else
  begin
    X0 := Max(0, FW - BW - 8);
    Y0 := 8;
  end;
  for Y := Y0 to Y0 + BH - 1 do
    for X := X0 to X0 + BW - 1 do
      if (X = X0) or (Y = Y0) or (X = X0 + BW - 1) or (Y = Y0 + BH - 1) or
         (X = X0 + 2) or (Y = Y0 + 2) or (X = X0 + BW - 3) or
         (Y = Y0 + BH - 3) then
        Px(X, Y, 255)
      else
        Px(X, Y, 0);
  for L := 0 to High(Lines) do
    for C := 1 to Length(Lines[L]) do
    begin
      I := Ord(Lines[L][C]);
      if (I < $20) or (I > $7E) then
        I := Ord('?');
      for Gy := 0 to LORES_FONT_H - 1 do
      begin
        Bits := LoresFont[I, Gy];
        for Gx := 0 to 7 do
          if ((Bits shr (7 - Gx)) and 1) <> 0 then
            Px(X0 + 8 + (C - 1) * 8 + Gx, Y0 + 6 + L * LORES_FONT_H + Gy, 255);
      end;
    end;
end;

procedure TSdlWindow.SetInvert(V: Boolean);
begin
  if V <> FInvert then
  begin
    FInvert := V;
    FOverlayChanged := True;   { forces the next Present to redraw }
  end;
end;

procedure TSdlWindow.ShowHostCursor(Show: Boolean);
begin
  if Show <> FCursorShown then
  begin
    FCursorShown := Show;
    if Show then
      SDL_ShowCursor(1)
    else
      SDL_ShowCursor(0);
  end;
end;

procedure TSdlWindow.ShowNote(const Msg: string);
begin
  SDL_SetWindowTitle(FWin, PAnsiChar(AnsiString(FTitle + '  -  ' + Msg)));
  FNoteUntil := GetTickCount64 + 4000;
end;

initialization
  InitExpand;
end.

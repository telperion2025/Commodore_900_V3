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
  The window can be resized (the screen keeps its shape, letterboxed)
  and goes full screen with Cmd-F, Cmd-Return, Alt-Return or F11.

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
    FNoteText: string;      { the on-screen note (bottom of the screen) }
    FOverlayChanged: Boolean;
    FMenuX0, FMenuY0, FMenuW, FMenuH: Integer;   { the menu box, pixels }
    FHover: Integer;        { menu line under the pointer, -1 = none }
    FFull: Boolean;         { full screen }
    FLinear: Integer;       { texture scale mode now set, -1 = unset }
    FDropText: Boolean;     { a Cmd+key was seen: drop its TEXTINPUT }
    FInvert: Boolean;
    FHeldSym: LongInt;      { --game-keys: the key held down, 0 = none }
    FCaptureHeld: Boolean;  { its TEXTINPUT is the text it repeats }
    FCursorShown: Boolean;
    procedure SetInvert(V: Boolean);
    procedure DrawBox(const Text: string; Place, Hover: Integer;
      out BX, BY, BW, BH: Integer);
    procedure FitRect(AW, AH: Integer; out X, Y, W, H: Integer);
    function WinToFb(WX, WY: Integer; out FX, FY: Integer): Boolean;
    function MenuLineAt(FX, FY: Integer): Integer;
  public
    { F2 presses seen by the last Poll (restore the hard disk, reboot) }
    RestorePresses: Integer;
    { F10 or Cmd-E presses seen by the last Poll (the emulator menu) }
    MenuPresses: Integer;
    { a click on the menu seen by the last Poll: the key of the entry
      clicked, #27 for a click outside the menu, #0 = none }
    MenuClick: Char;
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
    { show the last frame again (after a resize, or an expose) }
    procedure Present;
    { Drain all pending events.  Keys typed since the last call are
      returned in Keys, in order; DoSwap counts F1 presses; DoQuit is set
      when the window was closed. }
    procedure Poll(out Keys: string; out DoSwap: Integer;
      out DoQuit: Boolean);
    { Show a short message in the title bar for a few seconds (c900p
      --app has no terminal for its notes). }
    procedure ShowNote(const Msg: string; Ms: Integer = 4000);
    { full screen on or off (Cmd-F, Cmd-Return, Alt-Return, F11, or
      the menu) }
    procedure SetFullScreen(V: Boolean);
    property FullScreen: Boolean read FFull write SetFullScreen;
  end;

{ The key a menu line selects: ' X   text' -> 'X', ' Esc ...' -> #27,
  otherwise #0 (a heading, a blank or a help line). }
function MenuLineKey(const S: string): Char;

implementation

{ external 'SDL2' alone does not add -lSDL2 on Darwin (undefined _SDL_*
  at link); ask for the library explicitly. }
{$linklib SDL2}

const
  SDL_INIT_VIDEO = $00000020;
  SDL_WINDOWPOS_CENTERED = $2FFF0000;
  SDL_WINDOW_SHOWN = $00000004;
  SDL_WINDOW_RESIZABLE = $00000020;
  SDL_WINDOW_ALLOW_HIGHDPI = $00002000;
  SDL_WINDOW_FULLSCREEN_DESKTOP = $00001001;
  SDL_PIXELFORMAT_RGB24 = $17101803;
  SDL_TEXTUREACCESS_STREAMING = 1;

  SDL_QUIT_EV = $100;
  SDL_KEYDOWN = $300;
  SDL_KEYUP = $301;
  SDL_WINDOWEVENT = $200;
  SDL_WINDOWEVENT_FOCUS_LOST = 13;
  SDL_WINDOWEVENT_EXPOSED = 3;
  SDL_WINDOWEVENT_RESIZED = 5;
  SDL_WINDOWEVENT_SIZE_CHANGED = 6;
  SDL_TEXTINPUT = $303;
  SDL_MOUSEMOTION = $400;
  SDL_MOUSEBUTTONDOWN = $401;
  SDL_MOUSEBUTTONUP = $402;
  SDLK_F10 = $40000043;
  SDLK_F11 = $40000044;
  KMOD_GUI = $0C00;
  KMOD_ALT = $0300;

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

  { DrawBox placements }
  PLACE_CENTER = 0;
  PLACE_TOPRIGHT = 1;
  PLACE_BOTTOM = 2;

type
  TEvBuf = array[0..EV_SIZE - 1] of Byte;
  TSdlRect = record
    X, Y, W, H: LongInt;
  end;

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
function SDL_GetRendererOutputSize(R: Pointer; out AW, AH: LongInt): LongInt;
  cdecl; external 'SDL2';
function SDL_SetRenderDrawColor(R: Pointer; Cr, Cg, Cb, Ca: Byte): LongInt;
  cdecl; external 'SDL2';
function SDL_SetWindowFullscreen(W: Pointer; Flags: LongWord): LongInt;
  cdecl; external 'SDL2';
procedure SDL_SetWindowMinimumSize(W: Pointer; AW, AH: LongInt); cdecl;
  external 'SDL2';
function SDL_GetDisplayUsableBounds(Index: LongInt; out R: TSdlRect): LongInt;
  cdecl; external 'SDL2';
function SDL_SetTextureScaleMode(T: Pointer; Mode: LongInt): LongInt; cdecl;
  external 'SDL2';

function MenuLineKey(const S: string): Char;
begin
  Result := #0;
  if Copy(S, 1, 4) = ' Esc' then
    Result := #27
  else if (Length(S) >= 4) and (S[1] = ' ') and (S[2] <> ' ') and
          (S[3] = ' ') then
    Result := S[2];
end;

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
var
  R: TSdlRect;
  WW, WH: Integer;
  F: Double;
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
  { the window starts at Scale x the screen, shrunk (keeping its shape)
    to fit the desktop: 1024x800 is taller than a 13" laptop's desktop
    once the title bar is counted.  It can be resized, or made full
    screen, afterwards. }
  WW := FW * Scale;
  WH := FH * Scale;
  FillChar(R, SizeOf(R), 0);
  if (SDL_GetDisplayUsableBounds(0, R) = 0) and (R.W > 200) and
     (R.H > 200) then
  begin
    F := Min((R.W - 16) / WW, (R.H - 40) / WH);
    if F < 1 then
    begin
      WW := Round(WW * F);
      WH := Round(WH * F);
    end;
  end;
  FWin := SDL_CreateWindow(PAnsiChar(AnsiString(Title)),
    SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED, WW, WH,
    SDL_WINDOW_SHOWN or SDL_WINDOW_RESIZABLE);
  if FWin = nil then
    SdlFail('SDL_CreateWindow');
  SDL_SetWindowMinimumSize(FWin, FW div 4, FH div 4);
  FHover := -1;
  FLinear := -1;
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
  Bx, By, Bw, Bh: Integer;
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
  { the overlays are drawn over the screen's pixels each time (a row
    redrawn from the screen loses them; one that is not keeps them) }
  if FDiagText <> '' then
    DrawBox(FDiagText, PLACE_TOPRIGHT, -1, Bx, By, Bw, Bh);
  if (FNoteText <> '') and (FMenuText = '') then   { the menu covers it }
    DrawBox(FNoteText, PLACE_BOTTOM, -1, Bx, By, Bw, Bh);
  if FMenuText <> '' then
    DrawBox(FMenuText, PLACE_CENTER, FHover, FMenuX0, FMenuY0, FMenuW,
      FMenuH);
  SDL_UpdateTexture(FTex, nil, FBuf, FW * 3);
  Present;
end;

{ The largest rectangle of the framebuffer's shape that fits AW x AH,
  centred (the rest is black bars). }
procedure TSdlWindow.FitRect(AW, AH: Integer; out X, Y, W, H: Integer);
begin
  if AW * FH > AH * FW then
  begin
    H := AH;
    W := (AH * FW) div FH;
  end
  else
  begin
    W := AW;
    H := (AW * FH) div FW;
  end;
  X := (AW - W) div 2;
  Y := (AH - H) div 2;
end;

{ Copy the staging texture to the window, letterboxed: sharp pixels at
  a whole-number scale, smoothed otherwise (a shrunken 1-pixel line
  would vanish with plain sampling). }
procedure TSdlWindow.Present;
var
  OW, OH: LongInt;
  D: TSdlRect;
  X, Y, W, H, Mode: Integer;
begin
  OW := FW;
  OH := FH;
  if SDL_GetRendererOutputSize(FRen, OW, OH) <> 0 then
    SDL_GetWindowSize(FWin, OW, OH);
  FitRect(OW, OH, X, Y, W, H);
  D.X := X;
  D.Y := Y;
  D.W := W;
  D.H := H;
  if (W mod FW = 0) and (H mod FH = 0) then
    Mode := 0
  else
    Mode := 1;
  if Mode <> FLinear then
  begin
    SDL_SetTextureScaleMode(FTex, Mode);
    FLinear := Mode;
  end;
  SDL_SetRenderDrawColor(FRen, 0, 0, 0, 255);
  SDL_RenderClear(FRen);
  SDL_RenderCopy(FRen, FTex, nil, @D);
  SDL_RenderPresent(FRen);
end;

{ window point -> framebuffer pixel; False outside the picture }
function TSdlWindow.WinToFb(WX, WY: Integer; out FX, FY: Integer): Boolean;
var
  Ww, Wh: LongInt;
  X, Y, W, H: Integer;
begin
  FX := 0;
  FY := 0;
  Result := False;
  SDL_GetWindowSize(FWin, Ww, Wh);
  if (Ww <= 0) or (Wh <= 0) then
    Exit;
  FitRect(Ww, Wh, X, Y, W, H);
  if (W <= 0) or (H <= 0) then
    Exit;
  Result := (WX >= X) and (WY >= Y) and (WX < X + W) and (WY < Y + H);
  FX := EnsureRange((WX - X) * FW div W, 0, FW - 1);
  FY := EnsureRange((WY - Y) * FH div H, 0, FH - 1);
end;

{ the menu line at a framebuffer pixel: its index, -1 = outside the
  box, -2 = inside but on no line }
function TSdlWindow.MenuLineAt(FX, FY: Integer): Integer;
begin
  Result := -1;
  if (FMenuText = '') or (FX < FMenuX0) or (FY < FMenuY0) or
     (FX >= FMenuX0 + FMenuW) or (FY >= FMenuY0 + FMenuH) then
    Exit;
  Result := -2;
  if FY >= FMenuY0 + 6 then
    Result := (FY - FMenuY0 - 6) div LORES_FONT_H;
end;

function MenuLine(const Text: string; N: Integer): string;
var
  S: string;
  I: Integer;
begin
  S := Text;
  while N > 0 do
  begin
    I := Pos(#10, S);
    if I = 0 then
    begin
      S := '';
      Break;
    end;
    Delete(S, 1, I);
    Dec(N);
  end;
  I := Pos(#10, S);
  if I > 0 then
    S := Copy(S, 1, I - 1);
  Result := S;
end;

procedure TSdlWindow.SetFullScreen(V: Boolean);
begin
  if V = FFull then
    Exit;
  if V then
  begin
    if SDL_SetWindowFullscreen(FWin, SDL_WINDOW_FULLSCREEN_DESKTOP) <> 0 then
      Exit;
  end
  else
    SDL_SetWindowFullscreen(FWin, 0);
  FFull := V;
  FOverlayChanged := True;
end;

procedure TSdlWindow.Poll(out Keys: string; out DoSwap: Integer;
  out DoQuit: Boolean);
var
  Ev: TEvBuf;
  Sym: LongInt;
  Md: Word;
  I: Integer;
  Fx, Fy, L: Integer;
  C: Char;
begin
  if (FNoteUntil <> 0) and (GetTickCount64 >= FNoteUntil) then
  begin
    FNoteUntil := 0;
    FNoteText := '';
    FOverlayChanged := True;
    SDL_SetWindowTitle(FWin, PAnsiChar(AnsiString(FTitle)));
  end;
  MenuClick := #0;
  if FMenuText = '' then
    FHover := -1;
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
        end
        else if Ev[12] in [SDL_WINDOWEVENT_EXPOSED, SDL_WINDOWEVENT_RESIZED,
          SDL_WINDOWEVENT_SIZE_CHANGED] then
        begin
          FOverlayChanged := True;   { the next frame redraws in full }
          Present;                   { and this one fills the new size }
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
            scaled or letterboxed, and a Retina screen reports points,
            not pixels) }
          WinToFb(LongInt(U32(Ev, 20)), LongInt(U32(Ev, 24)), Fx, Fy);
          MouseX := Fx;
          MouseY := Fy;
          MouseSeen := True;
          if FMenuText <> '' then
          begin
            L := MenuLineAt(Fx, Fy);
            if (L >= 0) and (MenuLineKey(MenuLine(FMenuText, L)) = #0) then
              L := -1;
            if L < 0 then
              L := -1;
            if L <> FHover then
            begin
              FHover := L;
              FOverlayChanged := True;
            end;
          end;
        end;
      SDL_MOUSEBUTTONDOWN, SDL_MOUSEBUTTONUP:
        begin
          { SDL buttons: 1 left, 2 middle, 3 right }
          I := Ev[16];
          if (FMenuText <> '') and (U32(Ev, 0) = SDL_MOUSEBUTTONDOWN) then
          begin
            { the menu is up: a click picks an entry, or (outside the
              box) closes it; the machine does not see it }
            WinToFb(LongInt(U32(Ev, 20)), LongInt(U32(Ev, 24)), Fx, Fy);
            L := MenuLineAt(Fx, Fy);
            if L = -1 then
              MenuClick := #27
            else if L >= 0 then
            begin
              C := MenuLineKey(MenuLine(FMenuText, L));
              if C <> #0 then
                MenuClick := C;
            end;
          end
          else if (I >= 1) and (I <= 3) then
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
          if (Sym = SDLK_F11) or
             (((Md and KMOD_GUI) <> 0) and (Sym = Ord('f'))) or
             (((Md and (KMOD_GUI or KMOD_ALT)) <> 0) and
              ((Sym = SDLK_RETURN) or (Sym = SDLK_KP_ENTER))) then
          begin
            SetFullScreen(not FFull);
            FDropText := (Md and (KMOD_GUI or KMOD_ALT)) <> 0;
          end
          else if (Sym = SDLK_F10) or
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
    { a new page under a still pointer: keep the highlight only on an
      entry (the next motion recomputes it) }
    if (MenuText <> FMenuText) and (FHover >= 0) then
      if MenuLineKey(MenuLine(MenuText, FHover)) = #0 then
        FHover := -1;
    FMenuText := MenuText;
    FDiagText := DiagText;
    FOverlayChanged := True;
  end;
end;

{ A box of 8x16 text (white on black, white border) drawn into the RGB
  staging buffer: centred, at the top right, or at the bottom centre.
  Line Hover (if >= 0) is shown inverted.  BX..BH return the box. }
procedure TSdlWindow.DrawBox(const Text: string; Place, Hover: Integer;
  out BX, BY, BW, BH: Integer);
var
  Lines: array of string;
  I, L, Cols, X0, Y0, X, Y, Gx, Gy, C: Integer;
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
  case Place of
    PLACE_CENTER:
      begin
        X0 := Max(0, (FW - BW) div 2);
        Y0 := Max(0, (FH - BH) div 2);
      end;
    PLACE_BOTTOM:
      begin
        X0 := Max(0, (FW - BW) div 2);
        Y0 := Max(0, FH - BH - 12);
      end;
  else
    X0 := Max(0, FW - BW - 8);
    Y0 := 8;
  end;
  BX := X0;
  BY := Y0;
  for Y := Y0 to Y0 + BH - 1 do
    for X := X0 to X0 + BW - 1 do
      if (X = X0) or (Y = Y0) or (X = X0 + BW - 1) or (Y = Y0 + BH - 1) or
         (X = X0 + 2) or (Y = Y0 + 2) or (X = X0 + BW - 3) or
         (Y = Y0 + BH - 3) then
        Px(X, Y, 255)
      else
        Px(X, Y, 0);
  if (Hover >= 0) and (Hover <= High(Lines)) then
    for Y := Y0 + 6 + Hover * LORES_FONT_H to
             Y0 + 6 + (Hover + 1) * LORES_FONT_H - 1 do
      for X := X0 + 5 to X0 + BW - 6 do
        Px(X, Y, 255);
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
            if L = Hover then
              Px(X0 + 8 + (C - 1) * 8 + Gx, Y0 + 6 + L * LORES_FONT_H + Gy, 0)
            else
              Px(X0 + 8 + (C - 1) * 8 + Gx, Y0 + 6 + L * LORES_FONT_H + Gy,
                255);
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

{ A note on the screen (a box at the bottom; several lines split by
  #10) and in the title bar, for Ms milliseconds. }
procedure TSdlWindow.ShowNote(const Msg: string; Ms: Integer);
var
  T: string;
begin
  T := StringReplace(Msg, #10, '  ', [rfReplaceAll]);
  SDL_SetWindowTitle(FWin, PAnsiChar(AnsiString(FTitle + '  -  ' + T)));
  FNoteText := Msg;
  FOverlayChanged := True;
  FNoteUntil := GetTickCount64 + QWord(Ms);
end;

initialization
  InitExpand;
end.

{$mode objfpc}{$H+}
unit C900P.Sdl;

{ Minimal hand binding for SDL2 (libsdl2), used only when the emulator is
  built with -dHAS_SDL (USE_SDL=1 ./build.sh ...).  Without HAS_SDL the
  interactive front-end falls back to the ANSI terminal display and crt
  key polling, so the project has no hard dependency on SDL2.

  The window shows the hi-res 1bpp framebuffer as a monochrome picture
  (1024x800).  Keys come from SDL events: letters/digits/punct map through
  the same char->scan-code table as the crt path; F1 swaps the floppy
  medium; Esc or window-close quits. }

interface

uses SysUtils;

const
  SDL_INIT_VIDEO = $00000020;
  SDL_WINDOWPOS_CENTERED = $2FFF0000;
  SDL_RENDERER_ACCELERATED = $00000002;
  SDL_TEXTUREACCESS_STREAMING = 1;
  SDL_PIXELFORMAT_RGB24 = $17401803;
  SDL_EVENT_QUIT = $100;
  SDL_EVENT_KEYDOWN = $300;
  SDLK_RETURN = $0D;
  SDLK_ESCAPE = $1B;
  SDLK_SPACE = $20;
  SDLK_F1 = $4000003A;
  KMOD_CTRL = $00C0;

type
  PSDL_Window = Pointer;
  PSDL_Renderer = Pointer;
  PSDL_Texture = Pointer;

  TSDL_Keysym = record
    sym: Int32;
    mod_: Uint16;
  end;
  TSDL_KeyboardEvent = record
    keysym: TSDL_Keysym;
  end;
  TSDL_Event = record
    kind: Uint32;
    key: TSDL_KeyboardEvent;
  end;

  TSdlWindow = class
  public
    Win: PSDL_Window;
    Ren: PSDL_Renderer;
    Tex: PSDL_Texture;
    W, H: Integer;
    Buf: PByte;          { RGB24 staging buffer, W*H*3 }
    constructor Create(AW, AH: Integer; const Title: string);
    { blit a 1bpp framebuffer (MSB-first rows, PitchBytes per row) as
      monochrome RGB24 into the window }
    procedure Present1bpp(Vram: PByte; PitchBytes: Integer);
    { event polling: returns 'q' quit, 'f' floppy-swap, or a char for the
      guest (0 if none) }
    function Poll(out Ch: Char; out DoSwap, DoQuit: Boolean): Boolean;
    destructor Destroy; override;
  end;

implementation

function SDL_Init(flags: Uint32): Integer; cdecl; external 'SDL2' name 'SDL_Init';
function SDL_GetError: PAnsiChar; cdecl; external 'SDL2' name 'SDL_GetError';
function SDL_CreateWindow(title: PAnsiChar; x, y, w, h, flags: Uint32): PSDL_Window;
  cdecl; external 'SDL2' name 'SDL_CreateWindow';
function SDL_CreateRenderer(w: PSDL_Window; index: Integer; flags: Uint32): PSDL_Renderer;
  cdecl; external 'SDL2' name 'SDL_CreateRenderer';
function SDL_CreateTexture(r: PSDL_Renderer; fmt, access, w, h: Integer): PSDL_Texture;
  cdecl; external 'SDL2' name 'SDL_CreateTexture';
function SDL_UpdateTexture(t: PSDL_Texture; rect: Pointer; pixels: Pointer; pitch: Integer): Integer;
  cdecl; external 'SDL2' name 'SDL_UpdateTexture';
function SDL_RenderClear(r: PSDL_Renderer): Integer; cdecl; external 'SDL2' name 'SDL_RenderClear';
function SDL_RenderCopy(r: PSDL_Renderer; t: PSDL_Texture; src, dst: Pointer): Integer;
  cdecl; external 'SDL2' name 'SDL_RenderCopy';
procedure SDL_RenderPresent(r: PSDL_Renderer); cdecl; external 'SDL2' name 'SDL_RenderPresent';
function SDL_PollEvent(var ev: TSDL_Event): Integer; cdecl; external 'SDL2' name 'SDL_PollEvent';
procedure SDL_DestroyTexture(t: PSDL_Texture); cdecl; external 'SDL2' name 'SDL_DestroyTexture';
procedure SDL_DestroyRenderer(r: PSDL_Renderer); cdecl; external 'SDL2' name 'SDL_DestroyRenderer';
procedure SDL_DestroyWindow(w: PSDL_Window); cdecl; external 'SDL2' name 'SDL_DestroyWindow';
procedure SDL_Quit; cdecl; external 'SDL2' name 'SDL_Quit';

constructor TSdlWindow.Create(AW, AH: Integer; const Title: string);
begin
  inherited Create;
  W := AW;
  H := AH;
  if SDL_Init(SDL_INIT_VIDEO) <> 0 then
    raise Exception.Create('SDL_Init failed: ' + string(SDL_GetError));
  Win := SDL_CreateWindow(PAnsiChar(Title), SDL_WINDOWPOS_CENTERED,
    SDL_WINDOWPOS_CENTERED, W, H, 0);
  if Win = nil then
    raise Exception.Create('SDL_CreateWindow failed: ' + string(SDL_GetError));
  Ren := SDL_CreateRenderer(Win, -1, SDL_RENDERER_ACCELERATED);
  if Ren = nil then
    Ren := SDL_CreateRenderer(Win, -1, 0);
  if Ren = nil then
    raise Exception.Create('SDL_CreateRenderer failed: ' + string(SDL_GetError));
  Tex := SDL_CreateTexture(Ren, SDL_PIXELFORMAT_RGB24,
    SDL_TEXTUREACCESS_STREAMING, W, H);
  if Tex = nil then
    raise Exception.Create('SDL_CreateTexture failed: ' + string(SDL_GetError));
  GetMem(Buf, W * H * 3);
end;

procedure TSdlWindow.Present1bpp(Vram: PByte; PitchBytes: Integer);
var
  X, Y, B: Integer;
  Bit: Byte;
  Dst: PByte;
  Src: PByte;
begin
  if (Vram = nil) or (Buf = nil) then
    Exit;
  Dst := Buf;
  for Y := 0 to H - 1 do
    for X := 0 to W - 1 do
    begin
      Src := Vram + Y * PitchBytes + X div 8;
      Bit := (Src^ shr (7 - (X mod 8))) and 1;
      if Bit <> 0 then
        Dst^ := 255
      else
        Dst^ := 0;
      Inc(Dst);
      if Bit <> 0 then
        Dst^ := 255
      else
        Dst^ := 0;
      Inc(Dst);
      if Bit <> 0 then
        Dst^ := 255
      else
        Dst^ := 0;
      Inc(Dst);
    end;
  SDL_UpdateTexture(Tex, nil, Buf, W * 3);
  SDL_RenderClear(Ren);
  SDL_RenderCopy(Ren, Tex, nil, nil);
  SDL_RenderPresent(Ren);
end;

function TSdlWindow.Poll(out Ch: Char; out DoSwap, DoQuit: Boolean): Boolean;
var
  Ev: TSDL_Event;
  Sym: Int32;
begin
  Result := False;
  Ch := #0;
  DoSwap := False;
  DoQuit := False;
  while SDL_PollEvent(Ev) <> 0 do
  begin
    if Ev.kind = SDL_EVENT_QUIT then
    begin
      DoQuit := True;
      Result := True;
    end
    else if (Ev.kind = SDL_EVENT_KEYDOWN) then
    begin
      Sym := Ev.key.keysym.sym;
      if Sym = SDLK_ESCAPE then
        DoQuit := True
      else if Sym = SDLK_F1 then
        DoSwap := True
      else if (Sym >= $20) and (Sym < $7F) then
        Ch := Chr(Sym)
      else if Sym = SDLK_RETURN then
        Ch := #13;
      if (Ch <> #0) or DoSwap or DoQuit then
        Result := True;
    end;
  end;
end;

destructor TSdlWindow.Destroy;
begin
  if Tex <> nil then
    SDL_DestroyTexture(Tex);
  if Ren <> nil then
    SDL_DestroyRenderer(Ren);
  if Win <> nil then
    SDL_DestroyWindow(Win);
  SDL_Quit;
  if Buf <> nil then
    FreeMem(Buf);
  inherited Destroy;
end;

end.

# blit-0.1

Bitstream VERA per usare la scheda come acceleratore 2D (blitter, bitmap
640x480 a 1 bpp, cursore con forma software) e non come scheda video da
gioco. Parte da una copia dei sorgenti 48.0.1 (`../48.0.1`), che resta
intatta. Licenza MIT di vera-module (vedi `LICENSE`).

## Regola d'oro: l'hardware non cambia

La scheda VERA ha collegati: i pin audio verso il CODEC WM8524, i pin RGB del
VGA, i segnali di controllo verso la CPU (bus, IRQ), l'SD (SPI) e il quarzo
a 25 MHz. Il bitstream deve rispettarli:

- `vera_module.pcf` assegna ogni porta allo stesso pin del `.pdc` originale;
- `top` ha le stesse 19 porte (nome, direzione, larghezza) dell'originale.

`check_pins.py` lo verifica; `build.sh` e `test/run.sh` lo lanciano ogni volta.

## Differenze rispetto a 48.0.1

Tolti: audio (PSG, PCM, FIFO), uscita NTSC (composite), cache FX (con il
moltiplicatore/accumulatore) e le modalita' FX di ADDR1: line draw,
riempimento poligoni (anche a 2 bit) e affine, con i loro registri di
posizione/incremento/tile. Invariati: bus verso la CPU (con un registro di
pipeline in piu'), layer 0/1, sprite, palette, SPI/SD, WARMBOOT e dell'FX:
scritture trasparenti, modalita' a 4 bit, hop a 16 bit, incrementi di
indirizzo di ADDR0/ADDR1. Registri: stessi 32 indirizzi.

| Cosa | Com'e' ora |
| --- | --- |
| Pin audio | Collegati e pilotati: `i2s_idle.v` genera LRCK (clk/512) e BCK (clk/2) identici a `dacif.v`, dati sempre 0 (silenzio). `test/run.sh` li confronta ciclo per ciclo con l'originale. |
| `$1B-$1D` (ex AUDIO_*) | Liberi: leggono 0, le scritture non hanno effetto. |
| IEN bit 3, ISR bit 4 (ex audio FIFO) | Liberi: leggono 0. |
| DC_VIDEO modo di uscita | 1 = VGA; ogni altro valore = video spento (2 e 3 erano composite). |
| DC_VIDEO bit 3 e 2 (interlace, chroma disable) | Leggono 0, ignorati. |
| DC_VIDEO bit 7 (Current Field) | Legge 0: non ci sono piu' i campi del composite. |
| FX_CTRL (DCSEL 2, `$09`) bit 6, 5, 4 (cache write / fill / cycling) | Ignorati, leggono 0. |
| `$0C` con DCSEL 2 (moltiplicatore, accumulo, incremento cache) e `$0A` con DCSEL 2 bit 0 (poligoni a 2 bit) | Nessun effetto. |
| DCSEL 6 (accesso alla cache) | Nessun effetto. |
| FX_CTRL bit 1..0 (modo ADDR1: line draw, poligoni, affine) | Ignorati, leggono 0: ADDR1 e' sempre in modo normale. |
| `$09`-`$0C` con DCSEL 3, 4, 5 (posizioni, incrementi, tile base, mappa, clip) | Nessun effetto; leggono come ogni DCSEL >= 2 non usato (identita' `V`, 0, 1, 0). Era DCSEL 5 a restituire le lunghezze di riempimento: ora non piu'. |
| `$0A` con DCSEL 2 (tile base, clip) e `$0B` con DCSEL 2 (map size) | Nessun effetto. |
| Ricerca degli sprite (`sprite_renderer.v`) | 3 clock per sprite invece di 1: indirizzo da registro, poi confronto di riga registrato (`hit_r`), poi decisione. Serve a far chiudere il timing; l'immagine e' identica (test `sprites`), cambia solo il momento in cui uno sprite viene trovato nella riga. Su 128 sprite vuoti la ricerca costa 384 clock invece di 128, dentro il budget di 798 clock a riga. |
| VRAM `$1F9C0-$1F9FF` (era il PSG) | VRAM normale: nibble, 4 bit e trasparenza valgono anche li'. |
| Scritture a 32 bit (clear / scroll con la cache) | Non esistono piu': ogni scrittura e' un byte (o un nibble). |
| Latenza dei registri | +40 ns (registro di pipeline sul bus), contro almeno 2,2 us tra due accessi della CPU a 1,79 MHz. |
| Identita' (DCSEL 63) | `'V', 0, 1, 0` (era `'V', 48, 0, 1`). |
| `sprite_line_buffer.v` | Tolto un `assign` duplicato che Radiant accettava e Yosys no. |

## Build e test

    ./build.sh          # Yosys + nextpnr-ice40 + icepack, out/blit.bin
    test/run.sh         # tutti i test (Icarus Verilog); anche: i2s | addr | top

`NEXTPNR_ARGS="--seed 7" ./build.sh` per altri esiti di placement.
Se il timing a 25 MHz non e' rispettato non viene scritto nessun `.bin`.

Test (`test/`):

- `i2s`: `i2s_idle.v` identico a `dacif.v` originale su 20.000 cicli.
- `addr`: `addr_data.v` identico a quello di 48.0.1 su 600.000 cicli di
  accessi casuali, con ADDR1 in modo normale (4 bit, hop a 16 bit,
  trasparenza). Esclusi: le funzioni tolte e i flag nibble/4 bit/trasparenza
  per le scritture nell'area `$1F9C0-$1F9FF` (ex PSG, ora VRAM normale); l'area
  si legge dall'indirizzo della scrittura, non da `ib_addr`, perche' un
  fetch-ahead nello stesso ciclo sostituisce `ib_addr` e lascia i flag.
- `top`: `top` intero dai soli pin del bus: identita', registri, VRAM con
  auto-incremento su DATA0 e DATA1, IRQ di vertical blank, 525 righe per
  quadro e tre righe di un bitmap 640x480 a 1 bpp sui pin VGA.
- `sprites`: un quadro con sei sprite (4 bpp, da 8x8 a 64x64, flip, righe
  condivise, uno con indice 100) hashato pixel per pixel sui pin VGA. Il valore
  di riferimento e' l'hash del quadro disegnato dal codice sprite di 48.0.1
  (`SPRITES_GOLDEN`); con un guasto iniettato nella ricerca l'hash cambia.
  Offset di palette 0: il modello di simulazione della palette definisce solo le
  voci 0-15.

## Stato (2026-12-17)

Sintesi e place and route con Yosys 0.52 / nextpnr:

| Risorsa | Uso |
| --- | --- |
| LC | 3598 / 5280 (68%) |
| EBR | 17 / 30 |
| DSP | 0 / 8 |
| SPRAM | 4 / 4 (la VRAM da 128 KB) |

**Il timing chiude: 27,20 MHz contro 25** (nextpnr, un solo seed, senza
opzioni). `build.sh` scrive `out/blit.bin` (104 KB, non nel repo: `out/` e'
ignorato). **Mai programmato su una scheda.**
La storia dei percorsi critici (nextpnr):
cache FX sul bus (23,64 MHz) -> pipeline sul bus e cache tolta, ADDR1 con le
due somme (23,49 MHz) -> line draw/affine/poligoni tolti, ma il limite
passa nello sprite renderer (20,5 MHz): uscita della RAM attributi sprite ->
confronto di riga `ydiff` -> macchina a stati -> indirizzo della stessa RAM,
tutto in un clock -> ricerca sprite a tre fasi con indirizzo e `hit_r`
registrati (27,20 MHz). Il risultato di nextpnr dipende da seed e piazzamento,
quindi il margine (8%) va riverificato a ogni modifica.

Non ancora fatto: prova su scheda, blitter, cursore, emulatori,
documentazione dei registri.

## Da fare

1. Provare `out/blit.bin` su una scheda reale (il timing chiude in nextpnr a
   27,20 MHz, ma non e' mai stato programmato): stessi pin, stessi 32 registri.
2. Blitter 1 bpp (fill, copia con shift, maschere sui bordi, ROP, direzione
   per le sovrapposizioni, clipping) come master a priorita' piu' bassa di
   `vram_if.v`, con un modello C di riferimento.
3. Cursore con forma software (sprite esistenti, poi eventualmente un'unita'
   dedicata con modo "inverti").
4. Documentazione dei registri ed emulatori atari800, a2emu, VICE (dopo).

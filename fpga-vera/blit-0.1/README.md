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

Tolti: audio (PSG, PCM, FIFO), uscita NTSC (composite) e cache FX (con il
moltiplicatore/accumulatore e il riempimento poligoni a 2 bit, che ne
dipendevano). Invariati: bus verso la CPU (con un registro di pipeline in
piu'), layer 0/1, sprite, palette, SPI/SD, WARMBOOT e dell'FX: line draw,
riempimento poligoni, affine, scritture trasparenti, modalita' a 4 bit,
incrementi di indirizzo. Registri: stessi 32 indirizzi.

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
- `addr`: `addr_data.v` identico a quello di 48.0.1 su 600.000 cicli di accessi
  casuali (line draw, poligoni, affine, 4 bit, trasparenza), escluse le
  funzioni tolte.
- `top`: `top` intero dai soli pin del bus: identita', registri, VRAM con
  auto-incremento su DATA0 e DATA1, IRQ di vertical blank, 525 righe per
  quadro e tre righe di un bitmap 640x480 a 1 bpp sui pin VGA.

## Stato (2026-12-17)

Sintesi e place and route con Yosys 0.52 / nextpnr:

| Risorsa | Uso |
| --- | --- |
| LC | 4049 / 5280 (76%) |
| EBR | 17 / 30 |
| DSP | 0 / 8 |
| SPRAM | 4 / 4 (la VRAM da 128 KB) |

**Il timing non chiude: 23,49 MHz contro 25.** Nessun bitstream scritto.
Il registro di pipeline sul bus ha eliminato il percorso critico di prima
(scrittura del bus verso la cache FX), ma ora il limite e' un altro, sempre
in `addr_data.v` e gia' presente in 48.0.1: il calcolo di ADDR1. La
selezione dell'incremento (`incr_decr_1`), una somma a 17 bit e una seconda
somma con l'incremento di ADDR0 (il passo di line draw "incrementa 1 e 0")
fanno circa 39 ns. Non ho confrontato con Radiant, che per 48.0.1 chiude.

Non ancora fatto: prova su scheda, blitter, cursore, emulatori,
documentazione dei registri.

## Da fare

1. Far chiudere il timing a 25 MHz. Strade: altri seed di nextpnr
   (`NEXTPNR_ARGS="--seed N"`); precalcolare e registrare `incr_decr_1`;
   oppure togliere line draw / affine / poligoni, che il blitter sostituira'
   e che contengono questo percorso (da decidere con l'utente).
2. Blitter 1 bpp (fill, copia con shift, maschere sui bordi, ROP, direzione
   per le sovrapposizioni, clipping) come master a priorita' piu' bassa di
   `vram_if.v`, con un modello C di riferimento.
3. Cursore con forma software (sprite esistenti, poi eventualmente un'unita'
   dedicata con modo "inverti").
4. Documentazione dei registri ed emulatori atari800, a2emu, VICE (dopo).

# blit-0.1

Bitstream VERA per usare la scheda come acceleratore 2D (blitter, bitmap
640x480 a 1 bpp, cursore con forma software) e non come scheda video da
gioco. Parte da una copia dei sorgenti 48.0.1 (`../48.0.1`), che resta
intatta. Licenza MIT di vera-module (vedi `LICENSE`).

**Riferimento per il programmatore** (registri, discovery, scrivania, blitter, linee,
liste, tempi, esempi; in inglese, nello stile della documentazione ufficiale della
VERA): [`Documentation/VERA-BLIT-0.1-Programmers-Reference.md`](../../Documentation/VERA-BLIT-0.1-Programmers-Reference.md).
Questo file descrive invece il progetto: scelte, area, timing e test.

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
| `$1B-$1D` (ex AUDIO_*) | Finestra dei registri del blitter (vedi sotto). |
| IEN bit 3, ISR bit 3 (ex audio FIFO) | Ora: interrupt "blit finito" (vedi il blitter). |
| DC_VIDEO modo di uscita | 1 = VGA; ogni altro valore = video spento (2 e 3 erano composite). |
| DC_VIDEO bit 3 e 2 (interlace, chroma disable) | Leggono 0, ignorati. |
| DC_VIDEO bit 7 (Current Field) | Legge 0: non ci sono piu' i campi del composite. |
| FX_CTRL (DCSEL 2, `$09`) bit 6, 5, 4 (cache write / fill / cycling) | Ignorati, leggono 0. |
| `$0C` con DCSEL 2 (moltiplicatore, accumulo, incremento cache) e `$0A` con DCSEL 2 bit 0 (poligoni a 2 bit) | Nessun effetto. |
| DCSEL 6 (accesso alla cache) | Nessun effetto. |
| FX_CTRL bit 1..0 (modo ADDR1: line draw, poligoni, affine) | Ignorati, leggono 0: ADDR1 e' sempre in modo normale. |
| `$09`-`$0C` con DCSEL 3, 4, 5 (posizioni, incrementi, tile base, mappa, clip) | Nessun effetto; leggono come ogni DCSEL >= 2 non usato (identita' `V`, 0, 1, 2). Era DCSEL 5 a restituire le lunghezze di riempimento: ora non piu'. |
| `$0A` con DCSEL 2 (tile base, clip) e `$0B` con DCSEL 2 (map size) | Nessun effetto. |
| Ricerca degli sprite (`sprite_renderer.v`) | 3 clock per sprite invece di 1: indirizzo da registro, poi confronto di riga registrato (`hit_r`), poi decisione. Serve a far chiudere il timing; l'immagine e' identica (test `sprites`), cambia solo il momento in cui uno sprite viene trovato nella riga. Su 128 sprite vuoti la ricerca costa 384 clock invece di 128, dentro il budget di 798 clock a riga. |
| VRAM `$1F9C0-$1F9FF` (era il PSG) | VRAM normale: nibble, 4 bit e trasparenza valgono anche li'. |
| Scritture a 32 bit (clear / scroll con la cache) | Non esistono piu': ogni scrittura e' un byte (o un nibble). |
| Uscita video (`composer.v`, `video_vga.v`) | Un registro in piu' sul pixel mescolato (`display_data`) e sincronismi ritardati di un clock in piu' (3 stadi invece di 2): i pixel e HSYNC/VSYNC si spostano insieme, l'immagine sui pin VGA e' identica (test `sprites`, `top`). Toglie dal percorso critico la catena buffer riga sprite -> priorita' dei layer -> palette. |
| Layer renderer (`layer_renderer.v`) | La voce di mappa di 16 bit del tile corrente e' un registro (`cur_map_data`) caricato quando arriva la parola di mappa e quando si passa alla seconda voce della stessa parola, invece di un multiplexer sul contatore di tile. Stessi pixel e **stessi clock per riga** del renderer originale (test `layers`). Una scrittura di HSCROLL a meta' riga puo' ora cambiare la selezione della voce solo alla voce successiva (prima subito): la riga in corso e' comunque scorretta. |
| Stato al reset | Layer 0 acceso, uscita VGA accesa, layer 0 in bitmap 1 bpp 640 pixel (`L0_CONFIG` = `$04`, `L0_TILEBASE` = `$01`, base VRAM 0), VRAM `$0000-$95FF` riempita con la scrivania grigia: vedi "Scrivania all'accensione". Prima del reset layer, sprite e uscita erano spenti. |
| Latenza dei registri | +40 ns (registro di pipeline sul bus), contro almeno 2,2 us tra due accessi della CPU a 1,79 MHz. |
| Identita' (DCSEL 63) | `'V', 0, 1, 2` (era `'V', 48, 0, 1`); in piu' DCSEL 62 e 61: vedi "Discovery". |
| `sprite_line_buffer.v` | Tolto un `assign` duplicato che Radiant accettava e Yosys no. |

## Discovery: quale bitstream, quale versione

Il software usa gia' la discovery della VERA: con CTRL = `$7E` (DCSEL 63) i
registri `$09-$0C` leggono `'V', major, minor, build`. `WAIT_VERA` e la riga di
versione dell'handler PBI, e `vera_detect()` (`vera-tests/vera_detect.h`), si
basano su quel frame. Il bitstream lo mantiene e ne aggiunge due nello stesso
stile (letti da `$09-$0C`):

| DCSEL (CTRL) | Contenuto | Significato |
| --- | --- | --- |
| 63 (`$7E`) | `'V'`, major, minor, build | Release del bitstream: blit-0.1 legge `'V', 0, 1, 2` (build 2: linee oblique e liste di comandi; build 1: scrivania all'accensione). Il firmware standard legge 47 o 48 come major (FX, audio, composite). |
| 62 (`$7C`) | `'B','L','I','T'` | Famiglia. Una VERA standard legge qui `'V'`, major, minor, build: il primo byte distingue i due. |
| 61 (`$7A`) | iface, caps, nregs, 0 | `iface` = versione dell'interfaccia del blitter (sale a ogni modifica incompatibile dei registri: un driver per iface 1 deve rifiutare iface 2). `caps` = cosa c'e' dentro: bit 0 blitter, 1 sorgente a pattern 8x8, 2 copia con shift/ROP/REVX, 3 interrupt di fine blit, 4 scrivania all'accensione (vedi sopra), 5 lista di comandi (`LISTGO`), 6 linee oblique (`MODE` bit 3 e 4). `nregs` = numero di registri del blitter (indici `0..nregs-1`). |

Regole per chi cambia il bitstream: ogni build con un comportamento diverso
alza `build` (o `minor`) in `top.v` (`VERSION_*`); una modifica incompatibile dei
registri del blitter alza `BLIT_IFACE`; una funzione nuova aggiunge un bit di
`BLIT_CAPS` (e `BLIT_NREGS` se aggiunge registri). Il test `top` controlla i tre frame.

Lato software, in `vera_detect.h`: `vera_identify()` (riempie `vera_ident_t` con
famiglia, release, iface, caps, nregs), `vera_detect_blit()` (accetta solo la
famiglia BLIT) e `vera_detect_any()`. `vera_detect()` resta quello di prima e
**rifiuta** il blit (major < 47): i programmi che lo usano vogliono gli FX.

## Scrivania all'accensione

Dopo il reset la scheda mostra da sola, senza software, lo schermo grigio dei
Macintosh di System 6/7: una **scacchiera 50%** (pixel acceso quando x + y e'
pari) a 640x480 1 bpp, nero e bianco. La risoluzione non cambia: e' la stessa
del bitmap 1 bpp di GEOS, e il grigio sta nella VRAM `$0000-$95FF` (38.400
byte, righe da 80 byte), dove GEOS disegna finestre e icone sopra la
scrivania come su un vero schermo.

Come funziona (`boot_desktop.v`): dopo il reset una piccola macchina a stati
fa le stesse scritture di una CPU alla finestra del blitter e lancia due
riempimenti a costante: righe pari (DST 0, DPITCH 160 byte, 240 righe) con
`$AA`, righe dispari (DST 80) con `$55`. Dura circa 2,4 ms (meno di un
quadro). Solo dopo, layer 0 e uscita VGA si accendono, cosi' non si vede mai la
memoria casuale dell'accensione.

- **BUSY**: finche' la scrivania non e' finita il bit 7 di `$1D` e' 1 (anche
  tra i due riempimenti) e le scritture della CPU ai registri del blitter sono
  ignorate. Il software che usa il blitter, o scrive in VRAM `$0000-$95FF`,
  aspetta BUSY a 0 come fa gia' prima di ogni blit.
- Nessun interrupt di fine blit per i due riempimenti.
- Registri video al reset: `DC_VIDEO` = `$11` (layer 0, VGA) alla fine della
  scrivania, `L0_CONFIG` = `$04` (bitmap, 1 bpp), `L0_TILEBASE` = `$01`
  (640 pixel di larghezza, base 0), scroll 0, finestra attiva 640x480, bordo 0.
  Le scritture del software sovrascrivono tutto come sempre.
- Se la CPU scrive `DC_VIDEO` prima che la scrivania sia finita (il software
  che non aspetta), la scrivania non accende piu' nulla: vale quanto scritto
  dalla CPU.
- Palette (da `palette_ram.mem`): indice 0 nero, indice 1 bianco.
- La scrivania e' in VRAM: un software che cambia modo (testo, tile, sprite) la
  puo' lasciare li' o sovrascrivere; non occupa altro che quei 38.400 byte.
- Alternativa non fatta: 320x240 a 2 bpp con quattro grigi veri (nero, grigio
  medio, grigio chiaro, bianco) occuperebbe 19.200 byte, la meta', non lo
  stesso spazio; non serve finche' la risoluzione resta 640x480.
- `DCSEL 61` caps bit 4 dice che la scrivania c'e' (`VERA_BLIT_CAP_DESKTOP`
  in `vera_detect.h`); build 1.

## Blitter 1 bpp

Master della VRAM a priorita' piu' bassa (`if4` di `vram_if.v`: CPU, layer e
sprite passano sempre prima). Lavora a byte, con scritture a corsia (un byte, o
una parola intera nei riempimenti) e legge la destinazione solo quando serve
(ROP che la usa o byte di bordo con maschera parziale).

**Registri** (finestra su `$1B-$1D`, in `blitter.v`):

| Reg | Funzione |
| --- | --- |
| `$1B` | Indice del registro del blitter (6 bit), auto-incremento dopo ogni accesso a `$1C`. |
| `$1C` | Dato del registro indicato (lettura e scrittura). |
| `$1D` | Scrittura: bit 0 = GO, bit 1 = ABORT, bit 2 = LISTGO (lista di comandi). Lettura: bit 7 = BUSY. |

Le scritture ai registri durante BUSY vengono **ignorate** (GO compreso, e anche l'indice `$1B`: durante una lista l'indice e' del blitter).

| Indice | Registro |
| --- | --- |
| 00-02 | `DST` (17 bit): indirizzo del primo byte della prima riga |
| 03 | `DBIT` (0-7): pixel nel primo byte, 0 = il piu' a sinistra (bit 7) |
| 04-07 | `SRC`, `SBIT`, come sopra per la sorgente |
| 08-09, 0A-0B | `DPITCH`, `SPITCH`: byte tra due righe, **con segno**, 16 bit |
| 0C-0D | `WM1` (12 bit): larghezza in pixel - 1 (le coordinate inclusive di GEOS: `x1 - x0`) |
| 0E-0F | `HM1` (12 bit): altezza in righe - 1 |
| 10 | `ROP` (4 bit): risultato = `ROP[{src, dst}]` |
| 11 | `MODE`: bit 1:0 sorgente (0 byte costante `K`, 1 pattern 8x8, 2/3 copia dalla VRAM); bit 2 `REVX` (byte di una riga da destra a sinistra); bit 3 `LINE` (linea obliqua), bit 4 `YMAJ` (asse maggiore y) |
| 12 | `K`: byte costante |
| 13-15 | `PAT`: indirizzo (multiplo di 8) degli 8 byte del pattern |
| 16 | `PHASE` (0-7): riga del pattern usata dalla prima riga (la `y & 7` di GEOS) |

ROP: `C` copia, `E` OR, `6` XOR, `8` AND, `2` dst AND NOT src, `5` NOT dst, `3`
NOT src, `F` tutto a 1, `0` tutto a 0. Costante e pattern sono allineati ai byte
dello schermo (il pixel x usa il bit `7 - (x & 7)`), come i pattern di GEOS.
Una copia scorre di `SBIT - DBIT` bit con un imbuto tra byte adiacenti; le
maschere di bordo lasciano intatti i pixel fuori dal rettangolo.

**Sovrapposizioni**: se destinazione e sorgente si sovrappongono e la
destinazione sta dopo la sorgente in memoria, usare `REVX`, passare gli indirizzi
dell'**ultima** riga e i pitch negativi; altrimenti avanti. Le righe di
destinazione non devono sovrapporsi tra loro.
Il blit non legge mai due volte lo stesso byte sorgente; legge un byte sorgente
in piu' ai bordi (non cambia i pixel scritti).

### Linee oblique

`MODE` bit 3 (`LINE`) fa disegnare una linea di Bresenham di `HM1 + 1` pixel, un
pixel dopo l'altro (la logica dei rettangoli gira per ogni pixel, largo 1 e alto 1:
si riusa tutto, ROP compresi). `DST`/`DBIT`: primo pixel. `HM1` = L, i passi
dell'asse maggiore; `SPITCH` (10 bit bassi) = M, i passi dell'asse minore, `M <= L`;
**`WM1` deve essere 0**; L e M sono di 10 bit (fino a 1023: lo schermo ne vuole
639). `YMAJ` = 0: asse maggiore x, un pixel a destra per passo (`REVX` = 1: a
sinistra), asse minore y con `DPITCH` byte (negativo: verso l'alto) per passo
minore; `YMAJ` = 1: maggiore y, minore x. Bresenham: all'inizio `err = L >> 1`;
a ogni passo `err += M` e quando `err >= L` si fa `err -= L` e passa anche l'asse
minore. La sorgente e' la costante `K` (qualsiasi ROP; pattern e copia non ci sono
in una linea). Una linea non modifica nessun registro, quindi una lista puo'
disegnare piu' linee cambiando solo `DST`/`DBIT` o `HM1`/`SPITCH`.

### Lista di comandi

`LISTGO` (`$1D` bit 2) fa leggere al blitter dalla VRAM **voci da 4 byte** a
partire dall'indirizzo `DST` (parola allineata: i 2 bit bassi sono ignorati) e
le esegue come se una CPU scrivesse ai registri: la CPU prepara in VRAM una
sequenza di blit e fa partire tutto con una scrittura.

| Byte | Contenuto |
| --- | --- |
| 0 | bit 7 `GO`, bit 6 `END`, bit 5:0 indice del registro |
| 1 | dato |
| 2-3 | riservati (ignorati) |

Una voce scrive il dato nel registro (un indice sopra 22 non scrive niente: serve
per una voce di solo `GO` o `END`), poi se `GO` fa partire un blit con i registri
correnti e ne aspetta la fine, poi se `END` la lista si ferma: BUSY torna a 0 e
scatta l'interrupt di fine blit (i blit dentro una lista non ne danno). L'ultima
scrittura di una voce `GO` vale per quel blit (si puo' cambiare `MODE` nella voce
stessa). BUSY e' 1 per tutta la lista; ABORT la ferma. A fine lista l'indice `$1B`
resta all'ultima voce. Una lista senza `END` continua a leggere la VRAM: ABORT.

**Prestazioni** (simulate, 25 MHz, qualche punto percento di cicli RAM presi dal
video; una CPU a 1 MHz impiega circa 0,5 s per un'operazione a schermo intero):

| Operazione | Tempo |
| --- | --- |
| Riempimento schermo 640x480, colore pieno | 2,3 ms |
| Riempimento schermo con pattern 8x8 | 2,4 ms |
| Inversione (XOR) dello schermo | 9,6 ms |
| Copia 640x400, allineata | 6,7 ms |
| Copia 640x400, con shift di 3 bit | 8,0 ms (un clock in piu' per byte per l'imbuto) |
| Scroll di 4 righe di 600x300 (allineato) | 4,7 ms |
| XOR di un rettangolo 200x100 | 0,64 ms |
| Glifo 8x16 (OR) | 13 us |
| Icona 16x16 con shift | 18 us |
| Linea di 480 pixel (asse maggiore y) | 0,31 ms (0,64 us per pixel) |
| Linea di 640 pixel (orizzontale o a 45 gradi) | 0,41 ms |
| Lista di 16 glifi 8x16, una voce ciascuno | 0,21 ms (13,4 us a glifo: la lista costa pochissimo) |

L'interrupt "blit finito" e' ISR bit 3 (abilitato da IEN bit 3, azzerato scrivendo 1).

## Build e test

    ./build.sh          # Yosys + nextpnr-ice40 + icepack, out/blit.bin
    test/run.sh         # tutti i test (Icarus Verilog); anche: i2s | addr | top | sprites | blit | layers
    test/gatelevel.sh   # dopo ./build.sh: il netlist sintetizzato con lo smoke test `top` (lento)

La toolchain la sceglie `toolchain.sh` (chiamato da `build.sh` e `gatelevel.sh`):
`~/oss-cad-suite` se c'e' (riferimento: Yosys 0.57, nextpnr 0.9), altrimenti gli
strumenti di sistema se Yosys >= 0.30 (provati: 0.52 con nextpnr 0.7 su Debian 13);
`TOOLCHAIN=system` forza il PATH, `OSS_CAD_SUITE=DIR` un'altra cartella. Un Yosys
vecchio (lo 0.9 di Debian 11) viene rifiutato. `out/blit.toolchain` dice con
quale e' stato fatto `out/blit.bin`.

`NEXTPNR_ARGS="--seed 7" ./build.sh` per altri esiti di placement.
Non viene scritto nessun `.bin` se il timing a 25 MHz non e' rispettato **o se
l'Fmax di nextpnr e' sotto `MIN_FMAX`** (28,0 MHz di default: margine del 12%
sul clock di 25,0 MHz; `MIN_FMAX=29 ./build.sh` per alzarlo).
La sintesi usa il flusso abc9 di Yosys (predefinito): 130 LC in piu' di
`-noabc9` ma 2-3 MHz in piu' di Fmax.

Test (`test/`):

- `i2s`: `i2s_idle.v` identico a `dacif.v` originale su 20.000 cicli.
- `addr`: `addr_data.v` identico a quello di 48.0.1 su 600.000 cicli di
  accessi casuali, con ADDR1 in modo normale (4 bit, hop a 16 bit,
  trasparenza). Esclusi: le funzioni tolte e i flag nibble/4 bit/trasparenza
  per le scritture nell'area `$1F9C0-$1F9FF` (ex PSG, ora VRAM normale); l'area
  si legge dall'indirizzo della scrittura, non da `ib_addr`, perche' un
  fetch-ahead nello stesso ciclo sostituisce `ib_addr` e lascia i flag.
- `top`: `top` intero dai soli pin del bus: scrivania all'accensione (BUSY, `DC_VIDEO`
  / `L0_*` ai valori di reset, byte in VRAM, byte dopo il bitmap intatto, righe 0
  e 1 sui pin VGA), identita', registri, una lista con una linea a 45 gradi
  (indirizzo, IRQ, pixel in VRAM), VRAM con
  auto-incremento su DATA0 e DATA1, IRQ di vertical blank, 525 righe per
  quadro e tre righe di un bitmap 640x480 a 1 bpp sui pin VGA.
- `blit`: il blitter (con `vram_if` e la RAM) contro il modello C
  `blit_model.c`: 6000 casi casuali (riempimenti costanti e a pattern, copie con
  shift, sovrapposte in avanti e indietro, ogni ROP, pitch negativi, bordi, linee
  oblique in tutte le direzioni e fino a L = 1023, liste di comandi con voci
  ignorate, GO e END su voci con registro o di solo comando, byte riservati
  casuali, scritture dell'indice della CPU durante il lavoro) con
  tre livelli di contesa della RAM da parte di lettori casuali; dopo ogni blit
  si confronta la finestra toccata, alla fine tutta la VRAM. Il modello lavora
  pixel per pixel, sapendo nulla di byte e maschere: e' la specifica. Con
  guasti iniettati (maschera di bordo, direzione, imbuto, percorso veloce, ROP
  indipendente dalla destinazione; errore iniziale, passo di x e y, riporto di
  byte, bit di L e M, puntatore della lista, flag GO/END, interrupt per blit, blocco
  dell'indice: 27 guasti nelle linee e nelle liste, tutti scoperti) il test fallisce. Il traffico casuale
  della CPU durante un blit comprende scritture di `$1B` e letture di `$1C`: hanno scoperto che una
  lettura di `$1C` nello stesso clock in cui una voce di lista carica il proprio indice lo corrompeva
  (priorita' di `idx_r` corretta). `+BENCH=1` stampa i cicli
  per blit (`bench_gen.py`).
- `layers`: `layer_renderer.v` contro una copia del renderer originale
  (`layer_renderer_ref.v`), in tutti i modi (1/2/4/8 bpp, tile e bitmap, 8/16
  di larghezza e altezza, flip, scroll, dimensioni di mappa) con 1, 3 e 4 clock
  di latenza della RAM, 3600 righe: stessi pixel nel buffer riga e mai piu'
  clock per riga (il caso peggiore, 8 bpp tile, e' a 772 clock su 800 con RAM
  ideale: un clock in piu' per tile non entra). Con due guasti iniettati nella
  voce di mappa il test fallisce.
- `sprites`: un quadro con sei sprite (4 bpp, da 8x8 a 64x64, flip, righe
  condivise, uno con indice 100) hashato pixel per pixel sui pin VGA. Il valore
  di riferimento e' l'hash del quadro disegnato dal codice sprite di 48.0.1
  (`SPRITES_GOLDEN`); con un guasto iniettato nella ricerca l'hash cambia.
  Offset di palette 0: il modello di simulazione della palette definisce solo le
  voci 0-15.

## Stato (2026-12-17)

Sintesi e place and route con la toolchain di riferimento `~/oss-cad-suite` (Yosys 0.57,
nextpnr 0.9; il `yosys` di sistema di Debian 11, 0.9, e' troppo vecchio e `toolchain.sh` lo rifiuta).
Con gli strumenti di sistema di Debian 13 (Yosys 0.52, nextpnr 0.7) lo stesso sorgente da
5141 LC e 30,79 MHz (un seed): stesso esito, bitstream diverso.

| Risorsa | Con il blitter | Senza (commit `579fca5`, stessa toolchain) |
| --- | --- | --- |
| LC | 5142 / 5280 (97%) | 3592 (68%) |
| EBR | 17 / 30 | 17 |
| DSP | 0 / 8 | 0 |
| SPRAM | 4 / 4 (la VRAM da 128 KB) | 4 |
| Fmax (nextpnr, contro 25 MHz) | **31,8 MHz** (peggiore di 24 seed: **29,6 MHz**) | 27,0 MHz |

`build.sh` scrive `out/blit.bin` (104 KB, non nel repo: `out/` e' ignorato).
**Mai programmato su una scheda.**

**Il chip e' pieno al 97%** (138 LC liberi): linee e liste costano circa 230 LC
(il blitter passa da 903 a 1090 LUT; una prima versione con liste a burst, JUMP
e linee con piu' registri ne costava 370 e non entrava nel chip). Da qui in poi
ogni funzione nuova va pagata togliendo area altrove.

**Il margine di timing e' del 18-28%** (clock 25,0 MHz): 24 seed di nextpnr danno
tra 29,6 e 32,1 MHz (mediana 31,1), il `build.sh` standard 31,8 MHz, e `build.sh` rifiuta una
build sotto 28,0 MHz. Come ci si e' arrivati (partendo da 25,5 MHz con 2% di
margine, un seed su sei sotto i 25):

1. Registro sul pixel mescolato del composer e sincronismi ritardati di un clock
   in piu' (`video_vga.v`): taglia il percorso da 39 ns buffer riga sprite ->
   priorita' dei layer -> palette (25,5 -> 27,6 MHz).
2. Flusso abc9 di Yosys invece di `-noabc9` (+2-3 MHz, +130 LC).
3. Voce di mappa del tile in un registro nel layer renderer (percorso
   contatore di tile -> voce di mappa -> indirizzo del tile -> `bus_addr`, 9
   livelli di LUT); senza clock in piu' per tile (un clock in piu' fa uscire dalla
   riga il caso 8 bpp tile: provato e scartato) -> 29-32 MHz.
4. Nel blitter, registro sul byte sorgente letto prima dell'imbuto (percorso
   uscita RAM -> imbuto -> ROP); costa un clock per byte solo nelle copie con
   shift, non in quelle allineate ne' nei riempimenti.

Prima di ogni modifica si controlla con piu' seed (`NEXTPNR_ARGS="--seed N"`,
nextpnr e' deterministico a parita' di seed ma il piazzamento cambia molto da un
seed all'altro): il numero che conta e' il peggiore, non quello di un seed.

Storia dei percorsi critici (nextpnr, toolchain precedente):
cache FX sul bus (23,64 MHz) -> pipeline sul bus e cache tolta, ADDR1 con le
due somme (23,49 MHz) -> line draw/affine/poligoni tolti, ma il limite
passa nello sprite renderer (20,5 MHz): uscita della RAM attributi sprite ->
confronto di riga `ydiff` -> macchina a stati -> indirizzo della stessa RAM,
tutto in un clock -> ricerca sprite a tre fasi con indirizzo e `hit_r`
registrati (27,20 MHz) -> blitter (25,5 MHz, toolchain nuova) -> composer e
sincronismi (27,6) -> abc9 e layer renderer (29,8 nel peggiore di 24 seed, con la scrivania).

Non ancora fatto: prova su scheda, cursore, emulatori. Le liste non hanno `JUMP`
ne' burst (costavano 40 LC): una lista piu' lunga e' una lista piu' lunga.

## Da fare

1. Provare `out/blit.bin` su una scheda reale: stessi pin, stessi 32 registri.
2. Cursore con forma software (sprite esistenti, poi eventualmente un'unita'
   dedicata con modo "inverti").
3. BitBlt con maschera a tre operandi, testo (stringhe) e rettangolo di contorno
   in un solo comando, se serviranno a GEOS: ma il chip e' al 98%.
4. Emulatori atari800, a2emu, VICE (dal modello `test/blit_model.c`) e nuovo
   `VERA.SYS` / driver GEOS sulla discovery (`vera_detect_blit()`).

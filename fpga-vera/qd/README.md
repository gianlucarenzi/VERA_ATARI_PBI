# qd - VERAQD

> **La VERAQD e' una GPU a istruzioni, fatta per il lavoro grafico a finestre a 1 bit.**
> Non e' una scheda video con layer, sprite e palette: ha **un solo mestiere**, far disegnare a un **6502** (Atari con la
> scheda PBI, C64, Apple II) un ambiente grafico a finestre in bianco e nero, 640x480 a 1 bit, come **OpenGEOS, GEOS o il
> QuickDraw del System 7**. La CPU non disegna pixel: **spedisce primitive**, un comando alla volta (un rettangolo sono 9 byte), e la
> GPU le esegue mentre il 6502 prosegue il programma.

La VERAQD e':

* **una GPU con un insieme di istruzioni suo**: un processore a 16 bit dentro la FPGA, il **QDE** (4096 parole di programma,
  2 clock per istruzione, circa 0,1 us a 25 MHz), con un assemblatore (`tools/qdasm.py`) e un firmware di 4058 parole che *e'*
  QuickDraw. Le funzioni sono programma, non logica cablata: se ne aggiungono senza cambiare la scheda;
* **un motore QuickDraw**: la CPU scrive i comandi, un flusso di byte come le chiamate del Macintosh, in **un solo registro** (`$0D`) e la
  GPU tiene la porta grafica (bitmap, clip a 8 rettangoli, penna, pattern, modi, font), misura testo e rettangoli e risponde;
* **le primitive di un desktop**: rettangoli (riempi, cancella, inverti, cornice, pattern), rettangoli arrotondati, ovali, archi,
  poligoni, linee, testo (grassetto, corsivo, sottolineato), `CopyBits` e `CopyMask`, `ScrollRect` e `MoveRect`, porte grafiche
  salvabili, utility sui rettangoli, **cursore hardware 16x16 con maschera**, e le **immagini** (come le Picture di QuickDraw: una finestra si
  registra una volta nella VRAM e si ridisegna con *un* comando, `EXEC_LIST`);
* **un blitter a 1 bit** (16 ROP, linee, pattern 8x8) con 128 KB di VRAM e un video 640x480 a 1 bpp a due colori;
* **tolto tutto il resto, di proposito** (layer, sprite, palette, compositore, audio): un desktop a 1 bit non li usa, e le celle
  liberate sono servite al motore. **Il pinout, il bus e i 32 registri sono quelli della VERA**: la scheda non cambia.

Perche' serve a un 6502: a 1 MHz il tempo del disegno e' quasi tutto della CPU che prepara i pixel. Qui il 6502 scrive il comando
e basta: una `PAINT_RECT` costa alla GPU 17 us (166 istruzioni) piu' il blitter, e scrivere i suoi 9 byte costa alla CPU piu' che eseguirla.
Misurato in emulazione con OpenGEOS sull'Atari (`atari800 -veraqd`, PAL): la scena di prova passa da **152 quadri sulla VERA con la FX cache e 97 sul VEBRA
(blitter) a 22 sulla VERAQD**, e lo spostamento di un rettangolo 320x200 da 114 (VERA) e 6 (VEBRA) a **1 quadro**; il kernel diventa
12,8 KB piu' piccolo perche' tutto il codice di disegno della CPU sparisce. Quello che resta e' quasi solo il 6502 che scrive i comandi.

**Riferimento per il programmatore** (registri, protocollo, tutti i comandi, formati, tempi; in inglese):
[`Documentation/VERA-QD-Programmers-Reference.md`](../../Documentation/VERA-QD-Programmers-Reference.md).
Questo file descrive il progetto: scelte, architettura, area, timing, test, cosa manca.

> **Stato (2026-12-21).** Sorgenti RTL, firmware (livello 1 e 2: anche poligoni, archi, CopyMask, GetFontInfo), assemblatore,
> modello di riferimento e test sono scritti e passano in simulazione. Sintesi con Yosys 0.52 + nextpnr 0.7 **con le immagini: 4432 LC su 5280 (83%), 23 EBR su 30, 1 DSP,
> 4 SPRAM; nextpnr chiude il clock di 25,000 MHz (28,41 MHz con il seme 4 di `build.sh`: +14 %) e si scrive `out/qd.bin`** (gli altri semi non sono stati riprovati per la 0.2; prima delle immagini 4114 LC e
> 32,6 MHz: vedi "Area e timing"). Il margine misurato supera il 12 % (28 MHz) che si chiedeva all'inizio; per decisione dell'utente basta comunque chiudere i 25 MHz.
> La netlist dopo la sintesi e' simulata con `test/gatelevel.sh` (vedi "Test"): **stesse letture dal bus e stessi pin VGA dell'RTL** (2026-12-21, netlist di Yosys con i modelli di celle; non e' il piazzamento di nextpnr). **Niente e' ancora girato su una scheda.**
> Emulata in atari800, VICE e a2emu (`-veraqd`). Del "livello 2" mancano il ridimensionamento in CopyBits e gli stili di testo; le regioni sono semplificate: vedi "Cosa copre" e "Cosa manca".
> Versione del bitstream 0.2.0 (`'V',0,2,0`); i bitstream pubblicati sono in `bitstreams/`.

## Esempi

### Un comando, dalla 6502

Un comando e' un codice operativo e i suoi parametri, scritti uno dopo l'altro nel registro `QD_FIFO` (`$0D` della scheda: `$D10D` sull'Atari
PBI, `$DF0D` sul C64 con la scheda a `$DF00`, `$C40D` sull'Apple II con la scheda nello slot 4). `QD_FREE` (`$0F`) dice quanti byte restano liberi nella coda
(255 al massimo): un programma controlla quello e scrive. Un rettangolo nero, dall'angolo (20, 10) al (100, 50):

```
        ldx #0
next:   ldy $D10F          ; QD_FREE: byte liberi nella coda
        beq next
        lda cmd,x
        sta $D10D          ; QD_FIFO: un byte del flusso
        inx
        cpx #9
        bne next
        rts                ; la 6502 e' gia' libera: il disegno lo fa la GPU
cmd:    .byte $11          ; PAINT_RECT
        .word 10, 20, 50, 100    ; top, left, bottom, right (16 bit, byte basso per primo)
```

I nove byte sono `11 0A 00 14 00 32 00 64 00`. Altri comandi ricevono una risposta: `GET_PIXEL` (`$1F`, `h16`, `v16`) mette un byte nella stessa
porta, che si legge da `$0D` quando `QD_STATUS` (`$0E`) ha il bit RESULT.

### Una finestra

Questi sono i comandi che un programma manda dopo l'accensione per disegnare la finestra qui sotto (in stile System 6: ombra, cornice, barra del titolo a righe, caselle
di chiusura e zoom, barra di scorrimento con frecce, e dentro uno spicchio, un rettangolo arrotondato, una stella, un riempimento a mattoni, un ovale, una selezione invertita
e una linea): **27 comandi, 274 byte**. Dopo l'accensione la GPU ha gia' dipinto il desktop grigio e ha una porta grafica sullo schermo; la scena parte da li'.
Il listato e' generato da `tools/qd_demo.py`, che scrive anche i byte; `test/qd_demo.sh` li esegue **sul firmware del bitstream** (il simulatore del
processore, uguale all'RTL istruzione per istruzione) e salva lo schermo che ne esce.

![La finestra disegnata dai 27 comandi, sul firmware del bitstream](doc/veraqd-demo.png)

```
PAINT_RECT  shadow                     11 38 00 48 00 14 01 9C 01
ERASE_RECT  body                       12 30 00 40 00 0C 01 94 01
FRAME_RECT  frame                      10 30 00 40 00 0C 01 94 01
FILL_RECT   title bar stripes          14 31 00 41 00 43 00 93 01 FF 00 FF 00 FF 00 FF 00
ERASE_RECT  close box                  12 34 00 48 00 40 00 54 00
FRAME_RECT  close box                  10 34 00 48 00 40 00 54 00
ERASE_RECT  zoom box                   12 34 00 80 01 40 00 8C 01
FRAME_RECT  zoom box                   10 34 00 80 01 40 00 8C 01
FRAME_RECT  zoom box, inner            10 37 00 83 01 3D 00 89 01
MOVE_TO     under the title bar        0A 41 00 43 00
LINE_TO                                1D 93 01 43 00
FRAME_RECT  scroll bar                 10 44 00 83 01 0C 01 94 01
FILL_RECT   track                      14 54 00 84 01 FC 00 93 01 AA 55 AA 55 AA 55 AA 55
PAINT_POLY  arrow up                   29 03 8B 01 48 00 86 01 50 00 90 01 50 00
PAINT_POLY  arrow down                 29 03 8B 01 06 01 86 01 FE 00 90 01 FE 00
FRAME_OVAL                             19 54 00 54 00 A4 00 A4 00
PAINT_ARC   a quarter (0 up, clockwise) 51 54 00 54 00 A4 00 A4 00 00 00 5A 00
PEN_SIZE    2 x 2                      05 02 00 02 00
FRAME_ROUNDRECT                        15 54 00 B8 00 A4 00 30 01 10 10
PEN_NORMAL                             09
PAINT_ROUNDRECT                        16 68 00 CC 00 90 00 1C 01 0C 0C
FRAME_POLY  a five-point star          28 06 5A 01 56 00 70 01 9B 00 36 01 70 00 7E 01 70 00 44 01 9B 00 5A 01 56 00
FILL_RECT   a brick pattern            14 B8 00 54 00 F4 00 E0 00 FF 80 80 80 FF 08 08 08
PAINT_OVAL                             1A BE 00 FA 00 EE 00 4A 01
INVERT_RECT a selection                13 C8 00 96 00 E6 00 22 01
MOVE_TO     a line                     0A F0 00 EC 00
LINE_TO                                1D 68 01 B4 00
```

La scena costa al QDE circa 112.000 istruzioni con il desktop (circa 0,1 us l'una, il blitter a parte): `FRAME_OVAL`, `PAINT_ARC`, i poligoni e le linee sono quasi tutto,
perche' si disegnano riga per riga.

### Ridisegnare con un comando

Una finestra ricomposta spesso (perche' un'altra le e' passata sopra) non deve essere rimandata byte per byte: si **registra** una volta nella VRAM e si rilancia.
OpenGEOS lo fa per ogni finestra:

```
REC_BEGIN  70 00 FC 01 00 04    ; registra a $1FC00, spazio per 1024 byte (i comandi vengono eseguiti e anche scritti li')
   ... i 27 comandi della finestra ...
REC_END    71                   ; risponde con la lunghezza (2 byte): 274; 0 se non ci stava
...
EXEC_LIST  72 00 FC 01 12 01    ; la stessa finestra, ridisegnata con 6 byte (lista a $1FC00, 274 = $0112 byte)
```

### Schermate: OpenGEOS sull'Atari con la VERAQD

Sono le immagini della finestra `VERAQD [A8]` di atari800 (`-veraqd`, XL/XE PAL, il kernel di OpenGEOS con il Window e il Menu Manager e il modello di
emulazione del motore di questo bitstream: lo stesso `veraqd.c` che esegue il firmware, istruzione per istruzione). **Tutto quello che si vede lo disegna la GPU**:
la 6502 manda i comandi (`src/qd/qdq6502.s` di OpenGEOS e' l'unico file di disegno dell'Atari) e per ridisegnare le finestre coperte rilancia le immagini registrate.
Sono prese da OpenGEOS con `tests/app_check.sh atari -` e `atari SYSINFO.APP` / `WIDGETS.APP` (le applicazioni si caricano dalla scheda microSD). Non sono foto di una scheda:
**la VERAQD non e' ancora stata provata su una scheda reale**.

![Il desktop di OpenGEOS: barra dei menu, finestra Welcome, finestra dei file, icone, cestino](doc/veraqd-opengeos-desktop.png)

![System Information: un'applicazione dalla scheda, con le barre di avanzamento](doc/veraqd-opengeos-sysinfo.png)

![Widgets: pulsanti, caselle, selettori, disegnati con le primitive](doc/veraqd-opengeos-widgets.png)

## Regola d'oro: l'hardware non cambia

Stesso pinout, stessi 32 registri, stesso quarzo a 25 MHz (il PLL non e' usato), SPI verso la SD invariata, pin
audio pilotati a silenzio come in blit-0.1. `vera_module.pcf` assegna ogni porta allo stesso pin del `.pdc`
originale e `top` ha le stesse 19 porte: `check_pins.py` lo verifica a ogni build e a ogni test.

## La scelta: un motore programmabile, non una macchina a stati

La richiesta era di avere **tutte** le funzioni QuickDraw possibili, perche' una volta fatto l'hardware ci si
deve stare. Una macchina a stati cablata per ogni funzione fissa l'elenco il giorno in cui si sintetizza, e ogni
funzione in piu' costa celle che non ci sono (il blitter da solo ne usa 1100). Per questo il motore e' un
**processore piccolo con il programma in RAM** (EBR di 4096 parole):

* le funzioni QuickDraw sono **firmware** (`fw/*.s`, 4058 parole su 4096), non logica: aggiungerne una non
  costa area e non richiede una nuova sintesi, basta caricare un programma piu' lungo dal bus
  (`$11-$14`) o ricompilare `src/qd_fw.hex`;
* quello che l'RTL fissa davvero e' poco: le **primitive** (blitter a 1 bpp con 16 ROP, linee, pattern 8x8),
  il formato dei registri, la dimensione delle code (512+512 byte), la memoria programmi (4096 parole) e dati
  (512 parole), il cursore 16x16, i 128 KB di VRAM;
* si paga in velocita': 2 clock per istruzione (media 2,5 con le attese), cioe' circa 0,1 us per istruzione a
  25 MHz. Una `PAINT_RECT` costa 166 istruzioni (17 us) piu' il blitter; una `DRAW_STRING` di 20 caratteri
  circa 0,65 ms. E' comunque molto meno del tempo che una 6502 a 1 MHz impiega per scrivere il comando.

## Architettura

```
 CPU 6502 ---- bus 5 bit ----+----------------------------------------------------------+
                              |  top.v  (cattura del bus di blit-0.1, registri, IRQ)     |
                              |                                                          |
   $0D-$19, $1B-$1D           |   qde_sys.v                                              |
   FIFO comandi 512 B  -----> |    +-----------+   porte   +-------------+               |
   FIFO risposte 512 B <----- |    | qde_core  | <-------> | unita' I/O  |--> blitter    |
   carica-firmware            |    | (QDE)     |           | (FSM)       |--> unita' VRAM|
                              |    +-----------+           +-------------+--> cursore,   |
                              |                                              colori, base|
   $00-$04: addr_data (CPU alla VRAM) ----+                                               |
                              |           v                                              |
                              |   vram_if.v  (4 SPRAM, 128 KB; arbitro a priorita')      |
                              |      if0 CPU   if1 video   if4 QDE/blitter               |
                              |   mono_video.v: 640x480 1 bpp + cursore -> VGA           |
                              +----------------------------------------------------------+
```

File di `src/`:

| File | Cosa fa |
|---|---|
| `top.v` | Come blit-0.1: cattura del bus (stessi registri di pipeline), POR, registri `$00-$0C`, `$1E-$1F`, IRQ, SPI, WARMBOOT. Istanzia `qde_sys`, `mono_video`, `vram_if`, `addr_data` |
| `qde_core.v` | Il processore. Due clock per istruzione: **D** legge gli operandi e predecodifica (selezione del risultato, controlli dell'addizionatore, condizione di salto, indirizzi), **X** esegue con un AND-OR piatto. Registri, memoria dati, stack e memoria programmi in EBR; moltiplicatore 16x16 nel DSP |
| `qde_sys.v` | Code comandi e risposte, caricamento del firmware, unita' I/O (FSM con ack registrato), unita' VRAM, finestra del blitter condivisa (CPU se il QDE e' fermo), registri cursore / colori / base, idle e IRQ |
| `mono_video.v` | Video VGA 640x480@60 a 1 bpp: una parola da 32 bit per volta dalla VRAM (nessun line buffer), cursore 16x16 con maschera, due colori a 12 bit |
| `blitter.v`, `vram_if.v`, `main_ram.v`, `addr_data.v`, `spi/spictrl.v`, `i2s_idle.v`, `reset_sync.v` | Da blit-0.1, invariati |

### Il QDE

16 registri da 16 bit, flag Z N C V, memoria programmi 4096 x 16, memoria dati 512 x 16 (i primi 256 raggiungibili
con `LDA`/`STA`), stack di chiamate a 8 livelli, moltiplicatore 16x16 con la parte alta in `MH`. Istruzioni a 16 bit:

| Op | Istruzione |
|---|---|
| 0 | ALU, `fn` in bit 3:0: MOV ADD ADC SUB SBC AND OR XOR CMP TST MINS MAXS MUL MFH NEG NOT (`rd`, `ra`) |
| 1 | Shift: SHL SHR SAR (per registro o immediato a 4 bit), SWAP SEXT ZEXT RRC RLC |
| 2 3 | LDI rd,#imm8 (senza segno) / LUI rd,#imm8 (byte alto) |
| 4 5 6 | ADDI / CMPI (imm8 con segno) / ANDI |
| 7 8 | LD / ST `rd,[ra+off4]` |
| 9 | Bcc (condizione in `rd`, offset con segno di 8 bit, +-127 parole) |
| A B | JMP / CALL (indirizzo a 12 bit) |
| C | IN / OUT (bit 7 uscita, bit 6 "wide" = 2 byte, porta in 5:0) |
| D | RET, JR, LDP (legge una parola dalla memoria programmi), CALLR |
| E F | LDA / STA (indirizzo assoluto a 8 bit) |

Porte (il mondo esterno del firmware):

| IN | | OUT | |
|---|---|---|---|
| 0 GETB | un byte del flusso (wide: due, basso prima); aspetta se la coda e' vuota | 0 PUTB | un byte di risposta (wide: due) |
| 1 GETC | come GETB, ma qui il motore e' "a riposo" (BUSY=0) | 1 VAL, 2 VAH | indirizzo VRAM (bit 15:0; bit 16 e passo 0/+1/-1/+2) |
| 2 FCNT | byte nella coda | 3 VWR | scrive un byte nella VRAM, poi il passo |
| 3 VRD | legge un byte della VRAM, poi il passo | 4 BIDX, 5 BDAT | indice e dato dei registri del blitter |
| 4 BSTAT | stato del blitter (bit 7 BUSY) | 6 BGO | bit 0 avvia il blitter (aspetta che parta) |
| 5 SCAN | la riga video | 7 IRQ | alza ISR bit 3 |
| 6 VERS | versione dell'interfaccia | 8-11 | CURX CURY CURP CURC |
| | | 12-15 | COL0 COL1 VCTL FBASE |

`tools/qdasm.py` e' l'assemblatore (macro, `.include`, espressioni, salti lunghi `JEQ`...); la tabella delle
istruzioni e' la stessa di `src/qde_core.v` e di `test/qde_iss.h` (il simulatore a livello di istruzione).

### Il firmware

| File | Contenuto |
|---|---|
| `qd.s` | Inclusioni e tabella di salto di 128 comandi |
| `qd_defs.s` | Mappa della memoria dati (porta, clip, pattern, font, variabili di copia e linee), macro |
| `qd_core.s` | Reset (con la scrivania grigia), ciclo principale, porta (INIT / SET / SAVE_PORT, origine, clip, penna), SYNC / ECHO |
| `qd_rect.s` | `paint_local` (clip + pattern + blitter), rettangoli, FRAME, GET_PIXEL |
| `qd_line.s` | Linee: veloce con il blitter, generica a passi di penna |
| `qd_copy.s` | COPY_BITS (anche da RAM), SCROLL, MOVE, ordine di copia con sovrapposizione |
| `qd_text.s` | Font, larghezze, DRAW_CHAR / DRAW_STRING con grassetto, corsivo, sottolineato |
| `qd_shape.s` | Ovali e rettangoli arrotondati (tabelle dei bordi come in OpenGEOS) |
| `qd_util.s` | SECT, UNION, PT_IN, EMPTY, EQUAL, SUBTRACT, OFFSET, INSET |
| `qd_poly.s` | Poligoni (scanline pari-dispari) e archi (punti dell'ellisse con tavola del seno) |
| `qd_cmask.s` | COPY_MASK |
| `qd_sys.s` | Cursore, colori, base video, abilitazione, IRQ, versione |

## Cosa copre

Tutte le funzioni dichiarate da `OpenGEOS/inc/og_qd.h` (e quelle che OpenGEOS usa davvero: vedi
`docs/QDPROFILE.md` di OpenGEOS) sono comandi, e il firmware e' verificato contro un porting in C del
QuickDraw di OpenGEOS. Rispetto al QuickDraw del Macintosh:

| Famiglia Macintosh | Stato |
|---|---|
| Rettangoli: Frame / Paint / Erase / Invert / Fill | fatto |
| Rettangoli arrotondati e ovali: Frame / Paint / Erase / Invert | fatto (Fill con pattern: si imposta PenPat) |
| Linee, Move / MoveTo / Line / LineTo, PenSize / PenMode / PenPat / PenNormal / BackPat | fatto |
| Porte: SetPort, SetOrigin, ClipRect (e lista di 8 rettangoli), InitPort | fatto (porte salvabili nella VRAM) |
| Rettangoli e punti: SectRect, UnionRect, PtInRect, EmptyRect, EqualRect, OffsetRect, InsetRect, SubtractRect | fatto |
| CopyBits (modi 0-7, da VRAM o dal flusso), ScrollRect, MoveRect (sovrapposizione in ogni direzione) | fatto; **senza ridimensionamento** |
| GetPixel | fatto |
| Testo: TextFont, TextFace (grassetto, corsivo, sottolineato), TextMode, DrawChar, DrawString, CharWidth, StringWidth | fatto |
| TextBox | fatto (2026-12-21): `TEXT_BOX`, solo allineamento a sinistra; parole a capo agli spazi, ritorno a capo (13), parola lunga spezzata |
| Cursore: forma, posizione, visibilita' (in hardware) | fatto |
| Archi: Frame / Paint / Erase / Invert / FillArc | fatto (livello 2): poligono dei punti dell'ellisse ogni 6 gradi; un'ellisse intera fino a 255 x 255 e' esattamente l'ovale. AngleFromSlope, PtToAngle: **non fatto** |
| Poligoni: Frame / Paint / Erase / Invert / FillPoly | fatto (livello 2): fino a 125 vertici, riempimento pari-dispari, passato nel flusso (non c'e' OpenPoly / OffsetPoly: il poligono lo costruisce chi scrive il comando) |
| Regioni (OpenRgn, UnionRgn, PaintRgn, PtInRgn ...) | **semplificate** (2026-12-21): una regione e' una lista di rettangoli nel flusso (fino a 255, nessuna memoria): `FRAME_RGN`, `PAINT_RGN`, `ERASE_RGN`, `INVERT_RGN`, `FILL_RGN`, `PT_IN_RGN`; i rettangoli si disegnano in ordine (sovrapposti si ridisegnano). `OpenRgn`/`CloseRgn`, unione/intersezione/differenza e regioni salvate: **non fatto** |
| CopyMask | fatto (livello 2): quattro copie del blitter in strisce del buffer da 2 KB |
| Ridimensionamento in CopyBits, SeedFill, CalcMask | **non fatto** |
| GetFontInfo | fatto (livello 2): ascent, descent, larghezza massima, leading 0 |
| Stili di testo ombra, contorno, condensato, esteso; TextSize in scala | **non fatto** |
| Immagini (OpenPicture, ClosePicture, DrawPicture) | fatto (2026-12-20): `REC_BEGIN` / `REC_END` scrivono nella VRAM i comandi che il motore prende dal FIFO (e li esegue), `EXEC_LIST` li riesegue leggendoli dalla VRAM. **Senza traslazione ne' scala** (la lista disegna dove e' stata registrata); un `EXEC_LIST` dentro una lista e' un salto |

Il firmware occupa 4058 parole su 4096: ne rimangono 38 (le immagini sono costate 26 parole, e un po' di RTL; TEXT_BOX 327, con la cornice in comune con FRAME_RECT; le regioni semplificate 103). Il livello 2 e' costato 805 parole (poligoni e archi 545, di cui 91 della
tavola del seno; CopyMask 235; GetFontInfo 25). Le regioni complete (liste di scanline con unione, intersezione,
differenza) non ci stanno insieme al resto; stili di testo e ridimensionamento ci starebbero in parte.

**Immagini (2026-12-20).** Una misura di OpenGEOS sull'Atari (`tests/wmbench`, 16 ripetizioni, profilo per indirizzo nell'emulatore) ha
mostrato che il motore lavora solo il 5,9 % del tempo mentre un desktop viene ridisegnato: il limite e' la 6502 che riscrive ogni volta gli
stessi comandi (49 % del tempo nello strato che li manda, 24 % nel Window Manager, 18 % nel runtime del C sotto le callback). Quello che
solo il motore puo' fare e' **rieseguire un disegno gia' fatto senza che la CPU lo rimandi**: `REC_BEGIN addr, max` (da qui in poi ogni byte
del flusso che il motore prende dal FIFO viene scritto anche nella VRAM da `addr`, al piu' `max` byte; i comandi sono eseguiti come sempre), `REC_END` (risponde
con i byte scritti, o 0 se la registrazione non e' entrata in `max`: allora si ferma senza scrivere oltre il limite) e `EXEC_LIST addr, len` (i prossimi `len` byte del flusso si leggono dalla VRAM a `addr` invece che dal FIFO). Il
lavoro e' dell'RTL (`qde_sys.v`: l'indirizzo e il contatore del flusso `sa`/`sn`, quelli della registrazione `ra`/`rn`/`rec`, sei porte
OUT 16-21 e una IN 7; `GETB` e `GETC` guardano `sn`) e il firmware si limita a impostarli (26 parole). Non cambia nulla per la CPU: stessi 32
registri, stesso pinout. Un comando letto dalla VRAM costa al motore 4-6 clock in piu' per byte (un `PAINT_RECT` da 9 byte circa 2 us), `REC_BEGIN` +
`REC_END` 29 istruzioni, `EXEC_LIST` 16. La funzione si riconosce da `GET_VERSION` bit 8. Regole e limiti nel riferimento del
programmatore ("Pictures").

I poligoni e gli archi sono lenti rispetto al resto (circa 50 us a riga: una divisione per ogni attraversamento, e il ciclo visita
tutti i lati a ogni riga): un triangolo alto 150 righe costa 73000 istruzioni, circa 7 ms. Un'ellisse intera passa dal codice degli
ovali (38000 istruzioni per 200x200).

## Area e timing

Yosys 0.52 + nextpnr 0.7 (Debian 13), `./build.sh`:

| | blit-0.1 | qd |
|---|---:|---:|
| Celle logiche | 5142 (97%) | **4432 (83%)** (4114 prima delle immagini) |
| EBR | 17 | 23 (memoria programmi 16, registri 2, dati 2, stack 1, code 2) |
| DSP | 0 | 1 (il moltiplicatore) |
| SPRAM | 4 | 4 (la VRAM) |
| Fmax | 31,8 MHz | **28,41 MHz** con il seme 4 di `build.sh` (gli altri semi non sono stati riprovati per la 0.2; 32,6 MHz prima delle immagini, una sola semina) |

**Le immagini (2026-12-20) costano circa 318 LC**: il percorso critico e' quello del bus verso la finestra del blitter
(`access_addr`, a monte del multiplexer `halt_r`), che con l'83% di celle usate non si piazza piu' vicino; l'RTL delle immagini non e' sul percorso
critico, ma e' la sua area a peggiorarlo. **Il margine di 28 MHz (+12 %) e' superato dal seme 4 (28,41 MHz, +14 %)**: resta pero' una sola misura, e per decisione dell'utente
(2026-12-20) la condizione e' che il progetto chiuda il clock di **25,000 MHz**, che chiude. Chi vuole piu' margine puo' togliere area dall'unita' delle immagini (un contatore all'indietro dello spazio che resta al posto di `rn` e del comparatore, la
lunghezza calcolata dal firmware da `ra`; oppure registrare il confronto) e ripetere i semi con `tools/seeds.sh`. Il solo percorso che `icetime` (che non conosce i vincoli
di nextpnr) dice oltre i 40 ns e' combinatorio dal pin `extbus_a` al pin `extbus_d` (la lettura del bus, 54,2 ns; blit-0.1 41,3): conta il tempo di accesso dell'host
(centinaia di ns sull'Atari, sul C64 e sull'Apple II), non il clock.

La versione a un solo clock per istruzione (decodifica, lettura dei registri, addizionatore, multiplexer del
risultato e flag in 40 ns) chiudeva a 14 MHz e usava 5400 celle; il percorso a due fasi con predecodifica ha
dimezzato l'area (i registri sono finiti nelle EBR) e portato il timing a 32 MHz. Il costo e' una istruzione
ogni due clock.

## Test

`test/run.sh [pins|i2s|addr|blit|core|fw|desktop|sys|rtl|video]` (Icarus Verilog, un compilatore C, Python; non serve
la toolchain FPGA):

| Test | Cosa verifica |
|---|---|
| `pins` | pinout e porte di `top` identici all'originale |
| `i2s`, `addr`, `blit` | come in blit-0.1 (audio a riposo, `addr_data`, blitter contro `blit_model.c`) |
| `core` | il QDE contro `qde_iss.h`, programmi casuali in lockstep a ogni istruzione, con attese I/O casuali |
| `fw` | il firmware sul simulatore contro `qd_ref.h` (il QuickDraw di OpenGEOS portato in C): scene casuali di ogni gruppo di comandi, confronto della VRAM intera e delle risposte. Controllato con mutazioni (una condizione cambiata viene vista) e con la copertura delle righe del firmware (`QD_COV`) |
| `desktop` | dopo l'accensione la VRAM ha la scacchiera grigia e il video e' acceso |
| `sys` | discovery, code e contatori, comandi di sistema, registri del cursore, halt / restart, caricamento firmware |
| `rtl` | **il chip intero** (`top.v`) contro lo stesso riferimento, passando dai registri del bus: il testbench scrive i byte come la CPU e legge le risposte; confronto della VRAM. Lento (minuti) |
| `gatelevel` | (script a parte: `test/gatelevel.sh`) **il chip intero dai soli pin del bus** (`tb_qd_gl.v`): con il desktop del power-on, disegno, immagini, interrupt, cursore, colori e una somma di controllo dei pin VGA clock per clock, prima sull'RTL e poi sulla **netlist** del bitstream (`out/qd.json`, simulata con i modelli di celle di Yosys); i due log devono essere uguali. Lento (la netlist: quindici minuti o piu') |
| `video` | ogni pixel visibile di 16 frame (bitmap, cursore ai bordi e fuori, colori, cambio di base) contro un modello nel testbench, larghezza dei sincronismi, impulso di vblank. Lento (circa 10 minuti) |

Aiuti per cercare un errore in `qd_test` (variabili d'ambiente): `QD_STEP=1` esegue un comando alla volta e dice il primo dopo il
quale la VRAM del motore differisce da quella del riferimento; `QD_DUMPDIR=dir` salva allora flusso e VRAM iniziale (`fail.cmd`,
`fail.vram`, `fail.pos`); `QD_CHECKSRC=1` controlla che le aree sorgente siano uguali prima di eseguire; `QD_COV=listato` stampa le
righe del firmware che non sono mai girate. Le maschere di COPY_MASK scritte alla generazione stanno in 0x16000-0x1AFFF e non si
sovrappongono mai (il motore esegue dopo che l'intera scena e' stata generata); le sorgenti di COPY_BITS stanno sotto 0x16000.

`test/qd_bench.c` stampa il costo in istruzioni dei comandi comuni sul simulatore; `test/qd_demo.sh` esegue sul firmware il flusso dell'esempio di questo file e salva lo schermo
(`doc/veraqd-demo.png`). Non fatto: prova su scheda.

## Versioni e bitstream

La versione del bitstream e' in `src/top.v` (`VERSION_MAJOR`, `VERSION_MINOR`, `VERSION_BUILD`): DCSEL 63 legge
`'V', major, minor, build` (`'V',0,2,0` per questa versione; la 0.1 leggeva `'V',0,1,1`). Ogni volta che il
bitstream cambia si alza la versione in `src/top.v` e si committa il bitstream nuovo in `bitstreams/`, con la
versione nel nome. `build.sh` copia da solo `out/qd.bin` in `bitstreams/qd-<major>.<minor>.bin`.

| File | Versione | Contenuto |
|---|---|---|
| `bitstreams/qd-0.1.bin` | 0.1 (discovery `'V',0,1,1`) | ultimo bitstream della 0.1, prima di TEXT_BOX e regioni |
| `bitstreams/qd-0.2.bin` | 0.2 (discovery `'V',0,2,0`) | TEXT_BOX e regioni semplificate nel firmware (4058 parole) |

## Build

```
./build.sh          # assembla fw/qd.s in src/qd_fw.hex, sintetizza, piazza, impacchetta: out/qd.bin e bitstreams/qd-0.2.bin
test/run.sh         # i test veloci
```

`toolchain.sh` sceglie Yosys / nextpnr (oss-cad-suite in `~/oss-cad-suite` se c'e' , altrimenti quelli di sistema:
Debian 13 qui, Debian 11 in ufficio). `build.sh` non scrive il `.bin` se la verifica dei pin fallisce, se nextpnr non
chiude i 25 MHz o se Fmax e' sotto `MIN_FMAX` (25,0 MHz; `MIN_FMAX=28` chiede il margine del 12 %). `tools/seeds.sh` prova altri semi di nextpnr sulla stessa netlist.

## Cosa manca

1. Provare su scheda reale (in atari800, VICE e a2emu e' gia' emulata con `-veraqd`; `VERA.SYS` va riscritto).
2. Piu' margine sul clock (togliere area dall'unita' delle immagini), se la prima scheda lo chiede; la simulazione della netlist e' `test/gatelevel.sh`.
3. Il resto del livello 2: ridimensionamento in CopyBits, stili di testo, traslazione delle immagini, regioni complete (unione, intersezione, differenza, `OpenRgn`/`CloseRgn`; vedi la tabella sopra).
4. Ottimizzazioni del firmware: ovali e rettangoli arrotondati costano circa 190 istruzioni per riga perche' ogni
   riga passa da `paint_local`; unire righe uguali consecutive e un percorso corto per il clip singolo li
   porterebbe a un terzo. Lo stesso per i poligoni (lati attivi con passo incrementale invece di una divisione per
   attraversamento) e per il testo in grassetto / corsivo (880 istruzioni a carattere: la cella si costruisce riga per riga).
   Fatto: il carattere semplice dentro il clip va dritto al blitter (circa 100 istruzioni a carattere invece di 320: `tx_prep`
   e il percorso veloce di `draw_char` in `fw/qd_text.s`), e COPY_BITS costa 239 istruzioni invece di 269.
5. Il registro `$1A` e' riservato; i registri cursore diretti (`$15-$19`) non hanno un comando equivalente per
   la forma (solo `CURSOR_SHAPE`).

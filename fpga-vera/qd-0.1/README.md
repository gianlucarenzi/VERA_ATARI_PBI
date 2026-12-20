# qd-0.1

Bitstream VERA come **motore QuickDraw**: la CPU scrive comandi (un flusso di byte, come le chiamate QuickDraw
del Macintosh) in un solo registro e un piccolo processore dentro la FPGA, il **QDE**, disegna con il blitter,
tiene la porta grafica (clip, penna, pattern, font), misura testo e rettangoli e risponde. Parte da blit-0.1
(`../blit-0.1`, che resta intatta) e ne tiene il blitter, il bus verso la CPU, la SPI e il pinout; toglie layer,
sprite, palette e compositore, che per un desktop a 1 bpp non servono, e mette al loro posto un video
640x480 a 1 bit, un cursore 16x16 con maschera e il QDE. Licenza MIT di vera-module (vedi `LICENSE`).

**Riferimento per il programmatore** (registri, protocollo, tutti i comandi, formati, tempi; in inglese):
[`Documentation/VERA-QD-0.1-Programmers-Reference.md`](../../Documentation/VERA-QD-0.1-Programmers-Reference.md).
Questo file descrive il progetto: scelte, architettura, area, timing, test, cosa manca.

> **Stato (2026-12-20).** Sorgenti RTL, firmware (livello 1 e 2: anche poligoni, archi, CopyMask, GetFontInfo), assemblatore,
> modello di riferimento e test sono scritti e passano in simulazione. Sintesi con Yosys 0.52 + nextpnr 0.7 **con le immagini (2026-12-20): 4427 LC su 5280 (83%), 23 EBR su 30, 1 DSP,
> 4 SPRAM, 26,7-26,9 MHz** per un clock di 25 MHz: **sotto il margine richiesto (28), `build.sh` non scrive il bitstream** (3 semi provati: 0, 1, 2;
> prima delle immagini 4114 LC e 32,6 MHz: vedi "Area e timing"). **Niente e' ancora girato su una scheda**,
> ne' e' stata simulata la netlist dopo la sintesi. Del "livello 2" mancano regioni,
> ridimensionamento e stili di testo: vedi "Cosa copre" e "Cosa manca".

## Regola d'oro: l'hardware non cambia

Stesso pinout, stessi 32 registri, stesso quarzo a 25 MHz (il PLL non e' usato), SPI verso la SD invariata, pin
audio pilotati a silenzio come in blit-0.1. `vera_module.pcf` assegna ogni porta allo stesso pin del `.pdc`
originale e `top` ha le stesse 19 porte: `check_pins.py` lo verifica a ogni build e a ogni test.

## La scelta: un motore programmabile, non una macchina a stati

La richiesta era di avere **tutte** le funzioni QuickDraw possibili, perche' una volta fatto l'hardware ci si
deve stare. Una macchina a stati cablata per ogni funzione fissa l'elenco il giorno in cui si sintetizza, e ogni
funzione in piu' costa celle che non ci sono (il blitter da solo ne usa 1100). Per questo il motore e' un
**processore piccolo con il programma in RAM** (EBR di 4096 parole):

* le funzioni QuickDraw sono **firmware** (`fw/*.s`, 3628 parole su 4096), non logica: aggiungerne una non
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
| Cursore: forma, posizione, visibilita' (in hardware) | fatto |
| Archi: Frame / Paint / Erase / Invert / FillArc | fatto (livello 2): poligono dei punti dell'ellisse ogni 6 gradi; un'ellisse intera fino a 255 x 255 e' esattamente l'ovale. AngleFromSlope, PtToAngle: **non fatto** |
| Poligoni: Frame / Paint / Erase / Invert / FillPoly | fatto (livello 2): fino a 125 vertici, riempimento pari-dispari, passato nel flusso (non c'e' OpenPoly / OffsetPoly: il poligono lo costruisce chi scrive il comando) |
| Regioni (OpenRgn, UnionRgn, PaintRgn, PtInRgn ...) | **non fatto** (la lista di 8 rettangoli di clip le sostituisce, come in OpenGEOS) |
| CopyMask | fatto (livello 2): quattro copie del blitter in strisce del buffer da 2 KB |
| Ridimensionamento in CopyBits, SeedFill, CalcMask | **non fatto** |
| GetFontInfo | fatto (livello 2): ascent, descent, larghezza massima, leading 0 |
| Stili di testo ombra, contorno, condensato, esteso; TextSize in scala; TextBox | **non fatto** |
| Immagini (OpenPicture, ClosePicture, DrawPicture) | fatto (2026-12-20): `REC_BEGIN` / `REC_END` scrivono nella VRAM i comandi che il motore prende dal FIFO (e li esegue), `EXEC_LIST` li riesegue leggendoli dalla VRAM. **Senza traslazione ne' scala** (la lista disegna dove e' stata registrata); un `EXEC_LIST` dentro una lista e' un salto |

Il firmware occupa 3628 parole su 4096: ne rimangono 468 (le immagini sono costate 26 parole, e un po' di RTL). Il livello 2 e' costato 805 parole (poligoni e archi 545, di cui 91 della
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

| | blit-0.1 | qd-0.1 |
|---|---:|---:|
| Celle logiche | 5142 (97%) | **4427 (83%)** (4114 prima delle immagini) |
| EBR | 17 | 23 (memoria programmi 16, registri 2, dati 2, stack 1, code 2) |
| DSP | 0 | 1 (il moltiplicatore) |
| SPRAM | 4 | 4 (la VRAM) |
| Fmax | 31,8 MHz | **26,7-26,9 MHz** con le immagini (semi 0, 1, 2); 32,6 MHz prima (una sola semina: non e' stata fatta la media su 24 come per blit-0.1) |

**Le immagini (2026-12-20) costano 313 LC e circa 6 MHz**: il percorso critico e' quello del bus verso la finestra del blitter
(`access_addr`, a monte del multiplexer `halt_r`), che con l'83% di celle usate non si piazza piu' vicino; l'RTL delle immagini non e' sul percorso
critico, ma e' la sua area a peggiorarlo. **Da fare prima di una prova su scheda**: recuperare il margine di 28 MHz (togliere area dall'unita'
delle immagini: per esempio un contatore all'indietro dello spazio che resta al posto di `rn` e del comparatore, la lunghezza calcolata dal
firmware da `ra`; oppure registrare il confronto; poi ripetere i semi).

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
| `video` | ogni pixel visibile di 16 frame (bitmap, cursore ai bordi e fuori, colori, cambio di base) contro un modello nel testbench, larghezza dei sincronismi, impulso di vblank. Lento (circa 10 minuti) |

Aiuti per cercare un errore in `qd_test` (variabili d'ambiente): `QD_STEP=1` esegue un comando alla volta e dice il primo dopo il
quale la VRAM del motore differisce da quella del riferimento; `QD_DUMPDIR=dir` salva allora flusso e VRAM iniziale (`fail.cmd`,
`fail.vram`, `fail.pos`); `QD_CHECKSRC=1` controlla che le aree sorgente siano uguali prima di eseguire; `QD_COV=listato` stampa le
righe del firmware che non sono mai girate. Le maschere di COPY_MASK scritte alla generazione stanno in 0x16000-0x1AFFF e non si
sovrappongono mai (il motore esegue dopo che l'intera scena e' stata generata); le sorgenti di COPY_BITS stanno sotto 0x16000.

Non fatto: simulazione della netlist dopo la sintesi, prova su scheda. `test/qd_bench.c` stampa il costo in
istruzioni dei comandi comuni sul simulatore.

## Build

```
./build.sh          # assembla fw/qd.s in src/qd_fw.hex, sintetizza, piazza, impacchetta: out/qd.bin
test/run.sh         # i test veloci
```

`toolchain.sh` sceglie Yosys / nextpnr (oss-cad-suite in `~/oss-cad-suite` se c'e' , altrimenti quelli di sistema:
Debian 13 qui, Debian 11 in ufficio). `build.sh` non scrive il `.bin` se la verifica dei pin fallisce, se nextpnr non
chiude i 25 MHz o se Fmax e' sotto `MIN_FMAX` (28 MHz).

## Cosa manca

1. Provare su scheda (e in atari800 / VEBRA: l'emulatore va esteso con questi registri; `VERA.SYS` va riscritto).
2. Sintesi con piu' semi per avere il minimo di Fmax; simulazione della netlist.
3. Il resto del livello 2: regioni, ridimensionamento in CopyBits, stili di testo, traslazione delle immagini (vedi la tabella sopra).
4. Ottimizzazioni del firmware: ovali e rettangoli arrotondati costano circa 190 istruzioni per riga perche' ogni
   riga passa da `paint_local`; unire righe uguali consecutive e un percorso corto per il clip singolo li
   porterebbe a un terzo. Lo stesso per i poligoni (lati attivi con passo incrementale invece di una divisione per
   attraversamento) e per il testo in grassetto / corsivo (880 istruzioni a carattere: la cella si costruisce riga per riga).
   Fatto: il carattere semplice dentro il clip va dritto al blitter (circa 100 istruzioni a carattere invece di 320: `tx_prep`
   e il percorso veloce di `draw_char` in `fw/qd_text.s`), e COPY_BITS costa 239 istruzioni invece di 269.
5. Il registro `$1A` e' riservato; i registri cursore diretti (`$15-$19`) non hanno un comando equivalente per
   la forma (solo `CURSOR_SHAPE`).

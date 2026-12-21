# HANDOFF

Memoria committata per passare il lavoro tra computer e tra progetti diversi.
Chi riprende (persona o Claude) legge questo file per primo. Va aggiornato e
committato insieme al lavoro, a ogni commit che chiude un blocco.

Ultimo aggiornamento: 2026-12-21 (`fpga-vera/qd`: motore QuickDraw programmabile, RTL, firmware e test verificati in simulazione; sintesi con le immagini 4427 LC, 27,27 MHz con il seme 4 (25,5-27,3 MHz su 8 piazzamenti: chiude i 25,000 MHz, per decisione dell'utente basta questo; il margine di 28 MHz non c'e'); `test/gatelevel.sh` PASS sulla netlist di Yosys; `out/qd.bin` scritto; niente su scheda reale. Livello 2 in firmware: poligoni, archi, CopyMask, GetFontInfo. Immagini REC_BEGIN/REC_END/EXEC_LIST fatte e verificate in simulazione, atari800, VICE, a2emu e TESTQD, documentazione aggiornata).

## Progetti in questo repo

Altri progetti dell'utente in `~/Progetti` (non in questo repo, non esaminati):
`APPLE` (a2emu), `C64` (VICE), `X16`, `VERA_COMMON`, `atari800`, `AT2019`.

## Regola d'oro (decisa dall'utente)

**Non modificare l'hardware esistente.** Sulla scheda VERA restano collegati:
i pin audio verso il CODEC WM8524, i pin RGB del VGA, i segnali di controllo
verso la CPU (bus a 5 indirizzi, 8 dati, /CS /RD /WR, IRQ), l'SD (SPI) e il
quarzo a 25 MHz (unico clock, il PLL non e' usato). Cambia solo il bitstream.
Il software esistente (`VERA.SYS` ecc.) **non** va mantenuto compatibile: va
riscritto.

Fatto:
- Tolti audio (restano i pin con LRCK/BCK identici all'originale e dati a 0,
  `i2s_idle.v`), NTSC composite e cache FX (con moltiplicatore e poligoni a
  2 bit), e (su richiesta, 2026-12-17) line draw, riempimento poligoni e
  affine dell'FX con i loro registri. Restano trasparenza, 4 bit, hop a
  16 bit e gli incrementi di ADDR0/ADDR1.
- Registro di pipeline sul bus in `top.v` (+40 ns, invisibile alla CPU).
- `check_pins.py`: pin e porte di `top` identici all'originale (lanciato da
  build e test).
- Ricerca sprite in `sprite_renderer.v` a tre fasi per sprite (indirizzo da
  registro, confronto di riga registrato in `hit_r`, decisione): 3 clock per
  sprite invece di 1. Serve al timing; l'immagine non cambia.
- Test (`test/run.sh [i2s|addr|top|sprites]`), tutti PASS sul progetto attuale:
  - `i2s`: identico a `dacif.v`, 20.000 cicli.
  - `addr`: `addr_data.v` identico a 48.0.1 su 600.000 cicli casuali con ADDR1
    in modo normale. Le 3 differenze viste a meta' lavoro erano un artefatto
    del test (area PSG riconosciuta da `ib_addr` invece che dall'indirizzo
    della scrittura, con un fetch-ahead nello stesso ciclo): corretto.
  - `top`: identita', registri, VRAM con auto-incremento, IRQ di vertical
    blank, 525 righe per quadro, tre righe di bitmap 640x480 1 bpp sui pin VGA.
  - `sprites`: un quadro con sei sprite, hash pixel per pixel sui pin VGA,
    uguale a quello del codice sprite originale (`d1f8433f`, 5697 pixel
    accesi); con un guasto iniettato l'hash cambia. Offset di palette 0 perche'
    il modello di simulazione definisce solo le palette 0-15.
- Risorse (Yosys 0.52 + nextpnr): 3598 LC su 5280 (68%), 17 EBR su 30,
  0 DSP, 4 SPRAM su 4 (erano 4049 LC prima del taglio dell'FX).

**Il timing chiude: 27,20 MHz contro 25** (nextpnr, un seed, opzioni di
default). `build.sh` scrive `out/blit.bin` (104 KB, `out/` e' ignorato dal
git, si rigenera in ~5 minuti). **Mai programmato su una scheda.** Storia dei
percorsi critici: cache FX sul bus 23,64 MHz -> pipeline sul bus e cache tolta
(ADDR1 con due somme) 23,49 -> line draw/affine/poligoni tolti, limite nello
sprite renderer 20,5 -> ricerca sprite a tre fasi 27,20. Il risultato di
nextpnr dipende da seed e piazzamento: riverificare a ogni modifica.

Non fatto: prova su scheda (mai programmata), blitter, cursore, emulatori,
documentazione dei registri.

## Stato di fpga-vera/qd (2026-12-20)

Richiesta dell'utente: "una cartella alla pari di blit 1.0 con tutto il codice RTL per modificare il
bitstream (non l'hardware) e implementare QuickDraw; tutte le possibili funzioni QuickDraw, perche' una volta
fatto l'hardware dobbiamo sottostare a quelle impostazioni". Obiettivo di fondo: OpenGEOS (`~/Progetti/OpenGEOS`)
e' troppo lento in C, anche su una 6502 a 1 MHz; serve un solo sprite (il cursore), icone in VRAM, 640x480 a 1 bpp,
SD via SPI invariata, registri a 5 bit.

**Decisione (cambia la raccomandazione data prima, che era una FSM cablata):** un **motore programmabile**.
Una FSM per funzione fissa l'elenco quando si sintetizza e costa celle per ogni funzione; un piccolo processore
(QDE) con il programma nella EBR (4096 parole, caricabile dal bus) tiene le funzioni nel firmware: aggiungerne
non costa area. L'RTL fissa solo le primitive (blitter, 16 ROP, linee, pattern 8x8, cursore, code, 4096 parole
di programma, 512 di dati).

Dettagli, ISA, tabella dei comandi e di cosa manca: `fpga-vera/qd/README.md`; registri e comandi per chi
programma: `Documentation/VERA-QD-Programmers-Reference.md` (inglese).

**Versione 0.2 e bitstream versionati (2026-12-21, richiesta dell'utente).** La cartella e' `fpga-vera/qd`
(era `fpga-vera/qd-0.1`: il nome indicava la versione iniziale, non la famiglia). La versione del bitstream e'
in `src/top.v` (`VERSION_MAJOR`, `VERSION_MINOR`, `VERSION_BUILD`: ora `'V',0,2,0`); a ogni cambio di bitstream
si alza la versione e si committa il bitstream in `bitstreams/qd-<major>.<minor>.bin`. `build.sh` copia da solo
`out/qd.bin` in quel file. Committati: `bitstreams/qd-0.1.bin` (0.1.1, firmware prima di TEXT_BOX e regioni) e
`bitstreams/qd-0.2.bin` (0.2.0, firmware 4058 parole con TEXT_BOX e regioni semplificate).

**Livello 2 (2026-12-20, solo firmware: nessuna modifica dell'RTL, il core non e' stato toccato)**: `fw/qd_poly.s` (poligoni
0x28-0x2C con riempimento pari-dispari; archi 0x50-0x54 come poligono dei punti dell'ellisse ogni 6 gradi, e un'ellisse intera
fino a 255x255 passa dal codice degli ovali), `fw/qd_cmask.s` (COPY_MASK 0x24: quattro copie del blitter in strisce del buffer
da 2 KB), GET_FONT_INFO 0x37 in `qd_text.s`. Riferimento in `test/qd_ref.h` (pixel per pixel, con un algoritmo diverso da quello
del firmware), generatori in `qd_test.c` (gruppi 128 = poligoni e archi, 256 = CopyMask; il default e' 511). Costo: 805 parole di
programma (restano 654). Poligoni e archi sono lenti (circa 50 us a riga, 73000 istruzioni per un triangolo alto 150).
Verifiche del livello 2 (2026-12-20): `qd_test` gruppi 511/255/256/128/32 x 30 semi (4 scene x 80 comandi) uguali al riferimento;
mutazioni di poligoni, archi e CopyMask rilevate (i mutanti rimasti sono equivalenti: ordine dei punti di uguale ascissa, rettangoli
vuoti gia' scartati dal clip); RTL a chip intero 8 scene con poligoni, archi e CopyMask uguali al riferimento; `test/run.sh` completo
passato; `build.sh` invariato (4114 LC 77 %, Fmax 32,56 MHz: l'RTL non e' cambiato, il bitstream porta solo il firmware nuovo).

**Immagini (2026-12-20, richiesta dell'utente dopo il banco di OpenGEOS sull'Atari: "se si potesse accelerare ulteriormente il ridisegno di finestre coperte da altre ... se e' il caso di aggiungere questa funzionalita' al QD Engine di qd siamo ancora in tempo per farlo").**
Misura: nel banco del Window Manager di OpenGEOS (VERAQD in atari800) il motore lavora il 5,9 % del tempo, il resto e' la 6502 che riscrive gli stessi comandi.
Aggiunto (RTL + firmware): `REC_BEGIN vram_lo16, hi8, max16` ($70: da qui ogni byte che il motore prende dal FIFO e' scritto anche nella VRAM, al piu' `max` byte),
`REC_END` ($71: risponde con i byte scritti, **0 se non sono entrati in `max`**: allora si ferma e non scrive oltre il limite, cosi' una registrazione che sfugge non
copre font o scratch; il disegno e' stato eseguito comunque), `EXEC_LIST vram_lo16, hi8, len16` ($72: i prossimi `len` byte del flusso si leggono dalla VRAM; dentro una
lista e' un salto). Regole: la lista gira sulla porta com'e' al momento dell'`EXEC_LIST` (niente CLIP nelle liste), nessuna traslazione ne' scala, le risposte si
producono a ogni esecuzione. `GET_VERSION` bit 8 = immagini. RTL: `sa/sn` (flusso), `ra/rn/rec/rlim/rov` (registrazione), stati S_SR/S_SQ/S_RA/S_RB, porte OUT 16-21 e
IN 7 in `qde_sys.v`; firmware `fw/qd_pic.s` (26 parole). Verifiche: ISS 720 prove x 2 modi (`QD_PIC=1` registra e riesegue, `QD_PIC=2` aggiunge limiti che non
entrano), `tb_qd_sys` a livello di bus (letture larghe, salto fra liste, overflow, lista da 0 byte), RTL a chip intero (`QD_PIC=2 sh test/run_rtl.sh 5 2 60 511 2`
e altri due), emulatore atari800 (`veraqd.c`, stessa logica) e `TESTQD.COM` sezione [10] (PASS 77, FAIL 0). Costi: `REC_BEGIN`+`REC_END` 29 istruzioni,
`EXEC_LIST` 16, un comando letto dalla VRAM 4-6 clock in piu' per byte. **Sintesi: 4427 LC e 26,7-26,9 MHz (vedi README, "Area e timing"): il margine di 28 MHz non c'e'
piu', va recuperato togliendo area dall'unita' prima di provare la scheda.** Non ancora usate da OpenGEOS (e' il passo seguente, lato OpenGEOS).

**Percorso veloce dei glifi (2026-12-20, dopo il livello 2, solo firmware)**: `tx_prep` (una volta per DRAW_CHAR / DRAW_STRING) e il
ramo veloce di `draw_char` in `fw/qd_text.s`: il carattere semplice (senza grassetto / corsivo) con un solo rettangolo di clip, dentro
il clip e i limiti, e con il font sopra la bitmap in memoria, programma il blitter direttamente (variabili `GF_*` in `qd_defs.s`,
0xCC-0xCF e 0xDC-0xDE); ogni altro caso torna al percorso generico (CopyBits) con lo stesso risultato. DRAW_STRING di 20 caratteri:
6356 -> 2028 istruzioni (circa 100 a carattere, da 320). In `cb_blit` il confronto di direzione usa gli indirizzi byte e `cb_run` con un
solo pezzo salta il ciclo dei pezzi: COPY_BITS 269 -> 239 istruzioni. Firmware 3602 parole su 4096 (494 libere).
Test: `qde_iss.h` conta ora le copie del blitter con direzione sbagliata (`dir_bad`, regola: indietro se e solo se la prima riga di
destinazione parte dopo quella di origine) e `qd_test` le segnala: prima la direzione non era osservabile nel simulatore (il modello del
blitter legge da una copia della VRAM). Il generatore mette a volte la bitmap a 0x10000 (stesso blocco da 64 KB del font) o il font a
0x200 (sotto la bitmap), e il testo passa spesso da un clip proprio (CLIP_RECT / CLIP_RECTS). Mutanti rimasti: solo equivalenti (clip
disgiunti con NCLIP = 2; il limite superiore dei limiti, coperto dal controllo di y >= 0).

Comandi:

    cd fpga-vera/qd
    ./build.sh                         # assembla fw/qd.s -> src/qd_fw.hex, sintetizza: out/qd.bin (circa 10 minuti)
    test/run.sh                        # pins i2s addr blit core fw desktop sys (pochi minuti)
    test/run.sh rtl                    # il chip intero contro il riferimento (RTL_ARGS="seeds scenes cmds groups jobs")
    test/run.sh video                  # ~10 minuti
    cc -O2 -o /tmp/qd_bench test/qd_bench.c && /tmp/qd_bench src/qd_fw.hex   # costo dei comandi in istruzioni
    ../../../atari800/test/veraqd/run.sh   # il motore dell'emulatore (src/veraqd.c) contro le stesse scene

Trappole di qd:
- Il core legge `qd_fw.hex` dalla cartella di lavoro (`$readmemh`): `build.sh` lo genera in `src/` e lavora li'; i
  testbench copiano il file nella cartella da cui lanciano `vvp` e caricano il firmware anche con `+HEX=`.
- Il simulatore a livello di istruzione risponde a `IN VERS` con 0x8001 (bit 15 = "niente scrivania"): serve a far
  confrontare VRAM intere casuali. In RTL il bit 15 c'e' solo se si compila con `-DQD_SIM_NODESKTOP`; senza, il
  reset dipinge la scrivania (2,4 ms, BUSY alto) e accende il VGA.
- Test di COPY_MASK: le maschere vengono scritte nella VRAM del simulatore e del riferimento alla *generazione*, il motore esegue
  dopo; per questo stanno in 0x16000-0x1AFFF senza sovrapporsi mai (allocatore a salire, e quando finisce non ce ne sono piu') e le
  sorgenti di COPY_BITS stanno sotto 0x16000. Un errore di questo tipo sembra un bug del firmware: usare `QD_STEP=1`.
- Poligoni e archi usano la zona delle tabelle degli ovali (0x100-0x1FF) e annullano `IT_OW0/IT_OW1`; i vertici sono al massimo
  125, gli incroci di una riga al massimo 32 (lo spazio dei pezzi di copia, 0x80-0x9F).
- ISR bit 3 si alza a ogni "motore a riposo" oltre che con il comando IRQ: azzerarlo (scrivere 1) prima di abilitare IEN bit 3.
- Il cursore deve stare a un multiplo di 64 byte (maschera a 8 parole dopo i dati: nessun sommatore nel video).
- `VIDEO_BASE` vale dal quadro dopo; il cursore si legge una riga prima.
- `qd_test` (`QD_RTL=dir`) esporta le scene (comandi, VRAM prima e dopo, risposte) per `tb_qd_top.v`.
- Prima versione del core (un clock per istruzione): 5389 LC e 14 MHz. Non tornarci: il percorso critico era
  decodifica -> lettura registri -> addizionatore -> mux -> flag Z; ora Z e' calcolato pigro (da `zres`) e tutto
  quello che si puo' e' predecodificato nella fase D.

## Blitter e discovery (2026-12-17, seconda sessione)

## Prossimi passi (in ordine)

## Emulatore atari800: VERAQD (2026-12-20)

## Comandi

Strumenti: `yosys`, `nextpnr-ice40`, `icepack`, `iverilog`, `python3`, un
compilatore C per il modello. Non serve Lattice Radiant.

### Due computer, due toolset

1. `TOOLCHAIN=system`: gli strumenti nel PATH, qualunque versione (avvisa solo);
2. `OSS_CAD_SUITE=DIR`: quella cartella (deve avere il file `environment`);
3. `~/oss-cad-suite` se c'e' il suo `environment` (la toolchain di riferimento);
4. altrimenti gli strumenti di sistema, se Yosys >= 0.30 (`MIN_YOSYS`); se e'
   piu' vecchio si ferma e dice cosa installare (oss-cad-suite, release
   `linux-x64` di YosysHQ/oss-cad-suite-build, in `~/oss-cad-suite`).

`sh toolchain.sh` stampa cosa userebbe. `build.sh` lascia in `out/blit.toolchain`
con quale toolchain e' stato fatto `out/blit.bin`.

| | oss-cad-suite (ufficio, Debian 11) | di sistema (Debian 13) |
| --- | --- | --- |
| Yosys / nextpnr-ice40 | 0.57 / 0.9 (quello di sistema, 0.9, e' troppo vecchio) | 0.52 / 0.7 |
| LC su 5280 | 5142 | 5141 |
| Fmax (clock 25,0) | 31,8 MHz; peggiore di 24 seed 29,6 | 30,79 MHz, un seed solo |
| Test e gate-level | passano | passano (RTL, build, gate-level: 2026-12-17) |

## Trappole note

- Yosys non accetta due `assign` identici (Radiant si): corretto in
  `sprite_line_buffer.v`. La build open-source dell'originale 48.0.1 (script
  in `fpga-vera/oss/`, non committato) **non entra** nell'FPGA: 5623 LC su
  5280 (106%).
- `$readmemh("palette_ram.mem")` e' relativo alla cartella di lavoro: la
  build entra in `src/`.
- Togliendo un modulo si perdono i driver dei suoi ingressi: e' successo con
  `composer.display_current_field` (ora a 0). Guardare i warning "has no
  driver" di Yosys.
- nextpnr lascia un `.asc` anche se il timing fallisce: `build.sh` lo cancella.
- `ISR` bit 1 (LINE) si accende a ogni quadro anche se non abilitato (come in
  48.0.1): i test devono mascherarlo.

## Non committato / fuori da questo lavoro

- `fpga-vera/qd/`: committato (7e55bb9 motore e RTL, d23d207 livello 2, 06779f1 percorso veloce dei glifi, c95a14b lato emulatore,
  e9be856..27854c5 immagini, test gate-level PASS). Il lato emulatore delle immagini e' in `../atari800`, VICE e a2emu
  (`veraqd.c/.h`, `veraqd_fw.h`, gli stessi file). Stato 2026-12-21: `out/qd.bin` scritto (27,27 MHz, chiude i 25,000 MHz),
  nulla provato su scheda reale; documentazione aggiornata.
- `fpga-vera/oss/`: script e shim della build open-source di 47.0.2/48.0.1
  (e `out/` con 16 MB di log). Non committato, e' lavoro dell'utente.
- `vera_pbi_handler.rom` (radice del repo, costruito dal `Makefile` della radice) **viene ricreato a ogni build del firmware PBI**
  (detto dall'utente il 2026-12-20): se in `git status` risulta cancellato o modificato e' rumore della build. Non metterlo
  nei commit del lavoro sulla FPGA, a meno che l'utente lo chieda. qd non lo produce.

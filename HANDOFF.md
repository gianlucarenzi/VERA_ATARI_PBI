# HANDOFF

Memoria committata per passare il lavoro tra computer e tra progetti diversi.
Chi riprende (persona o Claude) legge questo file per primo. Va aggiornato e
committato insieme al lavoro, a ogni commit che chiude un blocco.

Ultimo aggiornamento: 2026-12-21 (`fpga-vera/qd`: motore QuickDraw programmabile, RTL, firmware e test verificati in simulazione; sintesi con le immagini 4427 LC, 27,27 MHz con il seme 4 (25,5-27,3 MHz su 8 piazzamenti: chiude i 25,000 MHz, per decisione dell'utente basta questo; il margine di 28 MHz non c'e'); `test/gatelevel.sh` PASS sulla netlist di Yosys; `out/qd.bin` scritto; niente su scheda reale. Livello 2 in firmware: poligoni, archi, CopyMask, GetFontInfo. Immagini REC_BEGIN/REC_END/EXEC_LIST fatte e verificate in simulazione, atari800, VICE, a2emu e TESTQD, documentazione aggiornata).

## Progetti in questo repo

1. **Atari PBI + VERA** (radice): handler PBI, `VERA.SYS`, programmi di prova
   in `vera-tests/`, fork di atari800 con VERA. Documenti: `README.md`,
   `DETAILED-PROJECT.md`. Questo progetto non e' stato toccato nell'ultima
   sessione.
   - Regola per l'emulatore: lanciare sempre atari800 con `-nopatch`.
2. **`fpga-vera/blit-0.1`** (vedi sotto): bitstream VERA come
   acceleratore 2D per un window manager.
3. **`fpga-vera/qd`** (nuovo, 2026-12-20, vedi "Stato di fpga-vera/qd"):
   lo stesso, ma con un processore (QDE) che esegue comandi QuickDraw.

Altri progetti dell'utente in `~/Progetti` (non in questo repo, non esaminati):
`APPLE` (a2emu), `C64` (VICE), `X16`, `VERA_COMMON`, `atari800`, `AT2019`.

## Regola d'oro (decisa dall'utente)

**Non modificare l'hardware esistente.** Sulla scheda VERA restano collegati:
i pin audio verso il CODEC WM8524, i pin RGB del VGA, i segnali di controllo
verso la CPU (bus a 5 indirizzi, 8 dati, /CS /RD /WR, IRQ), l'SD (SPI) e il
quarzo a 25 MHz (unico clock, il PLL non e' usato). Cambia solo il bitstream.
Il software esistente (`VERA.SYS` ecc.) **non** va mantenuto compatibile: va
riscritto.

## Obiettivo di blit-0.1 (deciso dall'utente)

- VERA come acceleratore per bitmap, blitter, icone, crop, spostamento
  finestre, font e glifi, per una CPU che puo' andare anche a 1 MHz.
- Grafica **640x480 a 1 bpp** (38.400 byte a pagina: 3 pagine entrano nei
  128 KB di VRAM).
- Mouse con **forma cambiabile dal software**.
- Stesso pinout, stessi 32 registri. Senza audio e senza NTSC (deciso).
- **Documentazione dei registri ed emulazione (atari800, a2emu, VICE) vengono
  dopo**, quando l'interfaccia e' stabile. (Fatti: documentazione e atari800,
  vedi "Emulatore atari800: VEBRA"; restano a2emu e VICE.)

## Stato di fpga-vera/blit-0.1 (2026-12-17)

Copia dei sorgenti di `fpga-vera/48.0.1` (che resta intatta), ridotta e
modificata. Dettagli e tabella registri: `fpga-vera/blit-0.1/README.md`.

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

Fatto e verificato **in simulazione** (nessuna prova su scheda; la netlist sintetizzata e' stata simulata con `test/gatelevel.sh`: PASS, vedi sotto):
- RTL: `qde_core.v` (processore a due fasi D/X con predecodifica), `qde_sys.v` (code, I/O, caricamento firmware),
  `mono_video.v` (640x480 1 bpp + cursore 16x16 con maschera), `top.v` (bus come blit-0.1). Blitter, `vram_if`,
  `addr_data`, SPI, I2S a riposo: da blit-0.1 invariati.
- Firmware `fw/*.s` (3628 parole su 4096), assemblatore `tools/qdasm.py`, simulatore `test/qde_iss.h`,
  riferimento C `test/qd_ref.h` (porting del QuickDraw di OpenGEOS).
- Tutte le funzioni di `OpenGEOS/inc/og_qd.h`: rettangoli, rettangoli arrotondati, ovali, linee (veloci con il
  blitter), penna/pattern/modi, porte salvabili, clip a 8 rettangoli, CopyBits (VRAM o flusso, sovrapposizione),
  ScrollRect/MoveRect, testo (grassetto, corsivo, sottolineato), utility sui rettangoli, cursore, colori, base video.
- Sintesi (Yosys 0.52 + nextpnr 0.7, Debian 13): con le immagini 4427/5280 LC (83%), 23 EBR, 1 DSP; prima delle immagini 4114 LC (77%), 32,6 MHz.
- **2026-12-20 sera (richiesta dell'utente: "verifica il bitstream con le immagini perche' non arriva ai 28 MHz di margine. Se e' possibile stare dentro con un clock di 25,000 MHz allora il build del bitstream si puo' fare")**:
  il vincolo che conta e' il clock di 25,000 MHz (periodo 40 ns), non il margine di 28 MHz che avevo messo io in `build.sh`. `MIN_FMAX=25.0 ./build.sh`
  (Yosys 0.52 + nextpnr 0.7): **nextpnr chiude a 26,70 MHz (PASS a 25,00 MHz) senza `--seed` (il piazzamento predefinito, che NON e' `--seed 0`: quello dà 27,19), `out/qd.bin` scritto (104.090 byte; `out/` e' ignorata da git, non si committa)**.
  Con `--seed` esplicito sullo stesso netlist (solo nextpnr, valori FINALI; in questo paragrafo e nel commit e9be856 il 26,70 era chiamato "seme 0": e' il predefinito, il seme 0 dà 27,19 (`tools/seeds.sh`); nel commit e9be856 il seme 5 e' scritto 25,95 per una lettura a meta' corsa: e' 27,06): 1 26,88, 2 26,74, 3 25,91, 4 **27,27**, 5 27,06, 6 25,54 MHz (7 e 8 fermati):
  tutti chiudono i 25 MHz, margine tra il 2 % e il 9 % (blit-0.1 aveva il 18-25 %). Il seme 4 e' il migliore. `iceunpack` + `icepack` restituiscono il `.bin` byte per byte. `icebox_vlog` non gestisce l'UP5K (errore sul PLL): niente
  simulazione del piazzamento; si simula il netlist di Yosys. Attenzione: `icetime` dice "25 MHz FAILED" (55 ns) ma il percorso e' **combinatorio dal pin
  `extbus_a` al pin `extbus_d`** (lettura del bus: nextpnr lo chiama `<async> -> <async>`, 54,2 ns; blit-0.1 41,3 ns), non passa dal clock a 25 MHz: conta il tempo
  di accesso dell'host (Atari 1,79 MHz, C64 e Apple II 1 MHz: centinaia di ns), non il vincolo del bitstream.
- `test/gatelevel.sh` + `test/tb_qd_gl.v` (nuovi): il chip intero dai soli pin del bus, con il desktop del power-on, disegno (rettangoli, ovale, linea,
  poligono, griglia di GET_PIXEL), immagini (registrazione, EXEC_LIST, overflow, lista che salta), interrupt, cursore e colori, e una somma di controllo dei pin VGA
  clock per clock; lo stesso file gira sull'RTL (`test/gatelevel.sh rtl`, 1-2 minuti: **PASS**, checksum VGA 3a5bad95) e sul netlist `out/qd.json`
  (lento), e i due log devono essere uguali. **Esito del confronto sul netlist (2026-12-21): PASS.** `test/gatelevel.sh` (RTL, poi la netlist di `out/qd.json` del `./build.sh` con seme 4) legge dal bus 71 valori uguali e i pin VGA danno la stessa
  somma di controllo, 6ac07422 (X sui pin: 0; colore 0: 9678 pixel, colore 1: 9934), 21 minuti per la netlist. Il primo giro (RTL 3a5bad95, netlist a972fe22) differiva sui pin VGA per cause
  del test, trovate con un checksum ogni 1000 clock e il log dei cambi dei pin: (1) l'RTL partiva con la VRAM a rampa e i contatori video vicini a fine quadro (scorciatoia `__ICARUS__`), la netlist con VRAM a
  zero e contatori a 0,0 -> interruttori `QD_ZERO_VRAM` (`main_ram.v`) e `QD_REAL_RESET` (`mono_video.v`), usati solo da `gatelevel.sh`; con essi i pin sono uguali per ogni 1000 clock fino a 122000;
  (2) il cursore partiva una riga piu' in alto nella netlist: `vline` del test contava anche il fronte X->0 dell'hsync al clock 1 (solo nell'RTL) -> `if (nclk > 4)`; `CURSOR_POS` ora e' chiamato
  100 clock dopo un hsync. Prova che la causa era questa: con la (2) l'RTL da' 6ac07422, la stessa somma che la netlist aveva gia' dato nel giro precedente. Nessuna differenza trovata nella netlist.
  Limite: e' la simulazione del netlist di Yosys con i modelli di celle, non del piazzamento di nextpnr (`icebox_vlog` non legge l'UP5K); vale per questo test e questo firmware.
- `README.md` di qd (2026-12-20, richiesta dell'utente: "esalta il fatto che la VERAQD e' una GPU con istruzioni, ottimizzata per il lavoro grafico a finestre a 1 bit per supportare processori 6502 [...] OpenGEOS, GEOS, System 7 QuickDraw" e "con esempi e screenshot"):
  riscritto l'inizio, con una sezione "Esempi" (un comando dalla 6502, una finestra di 27 comandi / 274 byte, registrare e ridisegnare con `EXEC_LIST`) e le schermate in `doc/`.
  `doc/veraqd-demo.png` viene da `test/qd_demo.sh` (`tools/qd_demo.py` fa il flusso, `test/qd_demo.c` lo esegue sul firmware del bitstream con il simulatore del processore).
- `test/run.sh [pins|i2s|addr|blit|core|fw|desktop|sys|rtl|video]`: tutti PASS (rtl e video sono lenti).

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

**Non fatto**: regioni, immagini (liste di comandi in VRAM: servirebbe leggere GETB dalla VRAM, cioe' una modifica di `qde_sys.v`),
ridimensionamento in CopyBits, stili di testo ombra/contorno/condensato/esteso, SeedFill/CalcMask, AngleFromSlope/PtToAngle;
sintesi con piu' semi; netlist dopo la sintesi; scheda reale; atari800/VEBRA e `VERA.SYS` per i nuovi registri;
percorsi veloci nel firmware per il testo in grassetto / corsivo (880 istruzioni a carattere), per ovali e rettangoli
arrotondati (190 istruzioni a riga) e per i poligoni (lati attivi incrementali). Il PLL a 50 MHz e'
stato discusso e scartato per ora: il design chiude a 32,6 MHz, servirebbe una pipeline piu' profonda in core e blitter.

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

Dettagli e tabelle: `fpga-vera/blit-0.1/README.md` (sezioni "Discovery" e
"Blitter 1 bpp"). In breve:

- **Blitter 1 bpp** (`src/blitter.v`): master di `vram_if` a priorita' piu' bassa
  (`if4`), registri su `$1B` (indice, auto-incremento) / `$1C` (dato) / `$1D`
  (GO, ABORT / BUSY). Fill con colore pieno o pattern 8x8, copia con shift di bit
  e maschere di bordo, ROP a 16 funzioni, pitch con segno, `REVX` per le
  sovrapposizioni, IRQ di fine blit su IEN/ISR bit 3. Riempimenti a parola
  intera (4 byte per scrittura).
- **Discovery** (richiesta dell'utente: il software deve poter sapere quale
  bitstream e quale versione): DCSEL 63 resta `'V', major, minor, build`
  (blit-0.1 = `'V',0,1,0`, il frame che gia' usano `WAIT_VERA`, la riga di
  versione dell'handler e `vera_detect()`); DCSEL 62 = `'BLIT'` (famiglia; una
  VERA standard legge `'V'` li'); DCSEL 61 = versione interfaccia del blitter,
  capacita', numero registri. Costanti `VERSION_*`, `BLIT_IFACE`, `BLIT_CAPS`,
  `BLIT_NREGS` in testa a `top.v`: **vanno aggiornate a ogni modifica** (regole
  nel README). `vera-tests/vera_detect.h`: `vera_identify()`,
  `vera_detect_blit()`, `vera_detect_any()` nuovi; `vera_detect()` invariato e
  **rifiuta** il blit (major < 47).
- **Modello di riferimento** `test/blit_model.c`: lavora pixel per pixel ed e' la
  specifica; genera anche i casi per `test/tb_blitter.v`. Base per gli emulatori.
- **Test**: `test/run.sh` (tutti PASS): i2s, addr, top (con i frame di identita'),
  sprites, blit (6000 blit casuali, tre livelli di contesa della RAM, confronto
  con il modello dopo ogni blit e su tutta la VRAM; cinque guasti iniettati
  vengono tutti scoperti) e layers (`layer_renderer.v` contro la copia
  `test/layer_renderer_ref.v` dell'originale: stessi pixel e stessi clock per
  riga in tutti i modi; guasti iniettati scoperti). Prestazioni simulate:
  riempimento schermo 2,3 ms, copia 640x400 allineata 6,7 ms (con shift 8,0),
  glifo 8x16 13 us.
- Il modello di simulazione `main_ram.v` (ramo Icarus) non scriveva la meta' alta
  della VRAM (indice a 15 bit su un array da 16384): corretto. Il ramo
  sintetizzabile era gia' giusto.
- **Scrivania all'accensione (richiesta dell'utente, 2026-12-17)**: dopo il reset la
  scheda mostra uno schermo grigio 50% in stile Macintosh System 6/7
  (scacchiera) a 640x480 1 bpp, in VRAM `$0000-$95FF`, senza software. La
  risoluzione NON cambia (per ora); l'alternativa 320x240 2 bpp con quattro
  grigi (19.200 byte, la meta') non e' stata fatta. `boot_desktop.v` fa le
  scritture di una CPU alla finestra del blitter (due riempimenti, `$AA` righe
  pari e `$55` righe dispari, ~2,4 ms), poi `top.v` accende layer 0 e VGA; i
  registri `L0_CONFIG`/`L0_TILEBASE` partono come bitmap 1 bpp 640. Mentre
  dipinge, BUSY di `$1D` = 1 e le scritture della CPU al blitter sono
  ignorate; nessun IRQ di fine blit. Build 1 (`'V',0,1,1`), caps bit 4
  (`VERA_BLIT_CAP_DESKTOP`). Il software deve aspettare BUSY prima di scrivere
  in VRAM `$0000-$95FF` (i test `sprites` e `top` lo fanno). Dettagli: README,
  "Scrivania all'accensione". Non ancora provata su scheda.
- **Linee oblique e lista di comandi (richiesta dell'utente, 2026-12-17)**, in
  `blitter.v`: `MODE` bit 3 `LINE` / bit 4 `YMAJ` (Bresenham, un pixel alla volta
  con la logica dei rettangoli 1x1; `HM1` = L, `SPITCH` = M, **`WM1` = 0**, L e M
  di 10 bit), e `LISTGO` (`$1D` bit 2): voci da 4 byte `{GO, END, idx[5:0]}`,
  dato, 2 riservati, lette dalla VRAM a partire da `DST` (allineato a parola).
  Niente registri nuovi (`BLIT_NREGS` resta 23), caps bit 5 lista e bit 6 linea
  (`VERA_BLIT_CAP_LIST`, `VERA_BLIT_CAP_LINE`), build 2 (`'V',0,1,2`). Mentre
  il blitter e' BUSY anche le scritture a `$1B` sono ignorate. Test: modello C
  con le linee (specifica pixel per pixel) e un interprete di liste indipendente,
  27 guasti iniettati tutti scoperti, smoke `top` con una lista e una linea
  attraverso il bus; gate-level sul netlist finale. Dettagli: README, "Linee
  oblique" e "Lista di comandi". **Costo: ~230 LC** (una prima versione con
  burst, JUMP e puntatore di lista leggibile ne costava 370 e non entrava): il
  chip e' al 97%, 138 LC liberi; la prossima funzione va pagata togliendo area.
  Non ancora provate su scheda.
- **Riferimento per il programmatore**: `Documentation/VERA-BLIT-0.1-Programmers-Reference.md`
  (inglese, stile della documentazione ufficiale della VERA: tabelle dei registri, discovery,
  scrivania, blitter, ROP, linee, liste, tempi, regole ed esempi presi dai test). Le tabelle sono
  generate con uno script; va aggiornato a mano a ogni cambio dei registri, della build o delle caps.
  Il gancio IRQ `vera_irq.s` conosce il bit 3 come AFLOW (lo maschera e non lo conferma): per
  l'IRQ di fine blit va esteso, o il programma scrive `$08` in `ISR` da se' (descritto nel riferimento).
- **Corsa corretta mentre si scriveva la documentazione**: una lettura CPU di `$1C` nello stesso
  clock in cui una voce di lista carica il proprio indice (`lf1_ack`) lo corrompeva (`win_rd`
  incrementava `idx_r`). Trovata con letture casuali di `$1C` nel testbench del blitter, corretta
  dando la priorita' a `lf1_ack` in `idx_r`; il test casuale ora la scopre se si toglie la correzione.
- **Timing (richiesta esplicita dell'utente: 25,0 MHz SEMPRE)**: con la toolchain di
  `~/oss-cad-suite` (Yosys 0.57, nextpnr 0.9) il progetto ha 5142 LC su 5280 (97%)
  e chiude a **31,8 MHz** con il `build.sh` standard; su 24 seed il peggiore e'
  **29,6 MHz** (+18% sui 25,0), mediana 31,1, il migliore 32,1 (misurato con linee e liste). `build.sh` rifiuta una build
  sotto `MIN_FMAX` (28,0 MHz). Partenza: 25,5 MHz con il blitter (2% di margine,
  un seed su sei sotto 25). Interventi, tutti con i test invariati:
  registro sul pixel mescolato del composer + sincronismi ritardati di un clock
  (`composer.v`, `video_vga.v`); sintesi abc9 (predefinita, non `-noabc9`:
  +130 LC, +2-3 MHz); voce di mappa del tile registrata in `layer_renderer.v`
  (`cur_map_data`, zero clock in piu': un clock per tile farebbe uscire dalla riga
  il caso 8 bpp tile, 772 clock su 800 con RAM ideale: provato e scartato);
  registro sul byte sorgente prima dell'imbuto nel blitter (stato `S_FUN`, +1
  clock per byte solo nelle copie con shift). Per ogni modifica futura: provare
  piu' seed, conta il peggiore. Percorso critico oggi: ancora nei renderer dei
  layer (contatori di tile -> indirizzo), 9-10 livelli di LUT con molto routing
  (97% di LC = congestione).
- Verifica post-sintesi (`test/gatelevel.sh`): il netlist di `out/blit.json`
  (abc9) simulato con `cells_sim.v` di Yosys e `tb_top_smoke.v`: PASS sul netlist
  finale (la SPRAM del modello parte a `x`, lo script la azzera come l'RTL).
  Con il 97% di LC usati il timing peggiora in fretta se si aggiunge logica.

## Prossimi passi (in ordine)

1. (fatto, margine 18-25%: vedi "Timing") Se serve altro spazio/margine: togliere
   cio' che il 1 bpp non usa (layer 1, modi tile/testo: decisione dell'utente;
   senza layer 1 si guadagnano ~800 LC e ~1,5 MHz).
2. Provare `out/blit.bin` su una scheda reale (pin e 32 registri invariati:
   `check_pins.py` lo garantisce sul sorgente, non sulla scheda).
3. Cursore: sprite hardware esistenti (4 bpp, cambio forma = cambio del
   puntatore, 2 byte); un cursore XOR richiede un'unita' dedicata.
4. BitBlt con maschera a tre operandi, testo (stringhe) e rettangolo di
   contorno in un solo comando, se serviranno a GEOS (il chip e' al 98%).
5. Poi: emulatori a2emu e VICE con il modello C (atari800 e' fatto, VEBRA e VERAQD: sotto),
   riscrittura di `VERA.SYS` e del driver GEOS sulle funzioni di discovery nuove.

## Emulatore atari800: VEBRA (2026-12-17)

La scheda blit-0.1 si chiama **VEBRA** (Versatile Embedded Blitter Retro Adapter).
In `../atari800` (repo separato) e' una personalita' del dispositivo PBI VERA:
`-vebra` al posto di `-verax16`, in modalita' PBI come l'originale. Dettagli,
opzioni e approssimazioni: `Documentation/EMULATOR-TESTS.{it,en}.md` (sezione
"La scheda VEBRA") e `DETAILED-PROJECT.md`.

- atari800: `src/vebra_blit.c/.h` (motore del blitter, port stato per stato di
  `blitter.v` + `boot_desktop.v`), modifiche in `src/pbi_verax16.c/.h`,
  `src/vera_video.c` (titolo, finder sprite a 3 clock), `src/Makefile.am`;
  `test/vebra/run.sh` (motore contro `blit_model.c`).
- Qui: `vera-tests/test_blit.c` -> `make TESTBLIT.COM` (PASS 86, FAIL 0 su
  `-xl -pal -nopatch -vebra -run TESTBLIT.COM`, anche NTSC).
- Nessuna ROM handler di default: quella VeraX16 scrive testo sul layer 1 e
  copre il desktop (`VERAX16_ROM` non e' usata con `-vebra`). ROM minimale per
  la VEBRA: `vebra_pbi_handler.s` -> `make vebra_pbi_handler.rom` (1296 byte
  usati su 2048), da dare con `-vebra-rom`. Come `vera_pbi_handler.s` non
  implementa funzioni (vettori CIO su `NONEED`, nome device `B`: scelta confermata
  dall'utente "per ora", si cambia in una riga dell'header); l'INIT aspetta
  la scheda e il desktop (BUSY), controlla `'BLIT'` (DCSEL 62) e disegna un
  banner (riquadro bianco con cornice, testo 6x8 a passo 6 pixel come flusso di
  bit, release/interfaccia/capacita' lette dalla scheda); senza VEBRA fa tre
  beep. Possibili estensioni (non scritte): tabella di salti per FILL/COPY/LINE,
  hook IRQ su VIMIRQ, ridisegno del desktop.
- Il motore e' esatto rispetto all'HDL a meno di 1 clock (13 benchmark) e i casi
  di uso sbagliato coincidono (testbench HDL, 6 semi con contese diverse).
  Approssimazioni: niente contesa sulla RAM, IRQ di fine blit in ritardo di al
  piu' una scanline Atari, scritture del blitter visibili dalla riga VERA dopo.
- Prove di emulatore: su Xvfb (`DISPLAY=:99`), non sul display dell'utente;
  se si usa il display reale: finestra emulatore in alto a sinistra, VERA in
  basso a destra con wmctrl nello stesso comando di lancio, sempre `-nopatch`.

## Emulatore atari800: VERAQD (2026-12-20)

La scheda qd si chiama **VERAQD**. In `../atari800` (repo separato, commit `0d5b8a1f` e poi `aa13e066` per le immagini, pushato) e' una
personalita' del dispositivo PBI VERA, come la VEBRA: `-veraqd` al posto di `-verax16` (con `-vebra` o
`-verax16` insieme vince la VERAQD). Opzioni `-veraqd`, `--use-veraqd`, `-veraqd-rom`, `-veraqd-fw F` e
`-veraqd-X` (= `-verax16-X`); chiavi di configurazione `VERAQD_ROM`, `VERAQD_FW`, `VERAQD_X` (letta come
`VERAX16_X`); niente `-veraqd-psg-volume`. Dettagli e approssimazioni: `Documentation/EMULATOR-TESTS.{it,en}.md`
("La scheda VERAQD") e `DETAILED-PROJECT.md`.

- atari800: `src/veraqd.c/.h` (port clock per clock di `qde_core.v` + `qde_sys.v`, sul modello di
  `test/qde_iss.h`; col blitter di `vebra_blit.c`), `src/veraqd_fw.h` (il firmware, 3628 parole), modifiche in
  `src/pbi_verax16.c/.h` e `src/vera_video.c` (immagine di `mono_video.v`, finestra "VERAQD [A8]"),
  `test/veraqd/run.sh`.
- **L'emulatore esegue il firmware vero.** `src/veraqd_fw.h` e' una copia: dopo aver cambiato `fw/*.s` rigenerarla
  (`python3 -I tools/qdasm.py fw/qd.s -o qd.hex` poi `python3 -I tools/fw2c.py qd.hex ../atari800/src/veraqd_fw.h`);
  `test/veraqd/run.sh` in atari800 rifiuta una copia diversa dal firmware di questo repo, poi fa girare nel
  motore le scene casuali di `qd_test` (`QD_RTL`) contro il riferimento C. `-veraqd-fw F` prova un hex senza
  ricompilare.
- Qui: `vera-tests/test_qd.c` -> `make TESTQD.COM` (PASS 77, FAIL 0 su `-xl -pal -nopatch -veraqd -run TESTQD.COM`, sezione [10] compresa),
  `make disk7-veraqd.atr` (`AUTORUN.SYS`); `vera-tests/vera_detect.h` ha la famiglia `VERA_FAMILY_QD` e
  `vera_detect_qd()`.
- Tempi: sulla durata di tre scene casuali il motore dista dall'RTL dello 0,1% o meno. Approssimazioni: nessuna
  contesa sulla RAM (un accesso del motore alla VRAM costa 6 clock fissi), IRQ al piu' una scanline Atari in ritardo,
  cambi a meta' riga visibili dalla riga dopo, `VIDEO_BASE` preso all'inizio del quadro, nessuna cache per riga.
- Trovato dal test dell'emulatore: `CHAR_WIDTH` risponde con **2 byte** (little endian), non 1: era sbagliata la
  Programmer's Reference (corretta), il firmware e il riferimento erano gia' coerenti.
- Prove di emulatore: come per la VEBRA, su Xvfb (`DISPLAY=:99`), sempre `-nopatch`; sul display vero finestra
  emulatore in alto a sinistra e VERAQD in basso a destra (il window manager non lascia posizionare al pixel).
  Attenzione a `pkill -f` con un pattern largo: ammazza anche l'emulatore lanciato sul display dell'utente.

## Comandi

    cd fpga-vera/blit-0.1
    ./build.sh                         # sintesi + place&route (da pochi minuti a ~15 secondo macchina e carico), rifiuta Fmax < MIN_FMAX (28,0); sceglie da solo la toolchain
    test/run.sh                        # tutti i test (top: ~4 min); anche: ... | blit | layers
    python3 -I check_pins.py           # controllo hardware immutato
    test/gatelevel.sh                  # dopo ./build.sh: il netlist sintetizzato (out/blit.json) con tb_top_smoke; lento

Strumenti: `yosys`, `nextpnr-ice40`, `icepack`, `iverilog`, `python3`, un
compilatore C per il modello. Non serve Lattice Radiant.

### Due computer, due toolset

Il progetto rimbalza tra il computer dell'ufficio (Debian 11) e un computer
con Debian 13. **Non si carica piu' a mano l'ambiente**: `build.sh` e
`test/gatelevel.sh` chiamano `fpga-vera/blit-0.1/toolchain.sh`, che sceglie:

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

- I due bitstream **non sono identici** (piazzamento diverso). Entrambi chiudono a
  25 MHz e superano `MIN_FMAX`, ma il peggiore su 24 seed e' misurato solo con
  oss-cad-suite: per la prima prova su una scheda reale usare un `blit.bin`
  fatto con la toolchain di riferimento (vedi `out/blit.toolchain`), o misurare
  i seed anche con quella di sistema (`NEXTPNR_ARGS="--seed N"`).
- `test/run.sh` non usa Yosys: solo `iverilog`, `cc`, `python3` (qui: Icarus 12.0,
  gcc 14, Python 3.13; cc65/ca65 2.19, e `vebra_pbi_handler.rom` rifatta qui e'
  identica byte per byte a quella committata). **Da annotare dall'ufficio**:
  `sh fpga-vera/blit-0.1/toolchain.sh; iverilog -V | head -1; cc --version | head -1; ca65 --version`.
- Il ramo oss-cad-suite di `toolchain.sh` e' stato provato qui solo con una
  finta cartella (selezione, ricaricamento sotto bash, Yosys vecchio rifiutato,
  `TOOLCHAIN=system`): con quella vera, sull'ufficio, va confermato alla prima
  `./build.sh` (se `environment` non mette `yosys` nel PATH, lo script aggiunge `bin/`).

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

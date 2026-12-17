---
title: "VERA X16 per Atari — Eseguire i test nell'emulatore"
subtitle: "Fork di atari800 con la scheda VeraX16 PBI"
lang: it
---

# Panoramica

I programmi di test in `vera-tests/` girano su un fork dell'emulatore
**atari800** (versione 5.2.0) che emula la scheda VeraX16 sul bus PBI
dell'Atari: registri VERA a `$D100-$D11F`, ROM handler da 2 KB a
`$D800-$DFFF` (selezionata dal latch PBI `$D1FF`).

L'emulatore si trova accanto a questo repository:

```
~/Progetti/ATARI/
├── atari800/                 emulatore (src/atari800 è l'eseguibile)
│   └── vera_pbi_rom -> ../VERA_ATARI_PBI
└── VERA_ATARI_PBI/           questo repository (ROM, driver, test)
```

Tutti i comandi seguenti si eseguono **dalla radice di questo repository**
(`VERA_ATARI_PBI`), quindi l'emulatore è `../atari800/src/atari800`.
Per brevità:

```sh
EMU=../atari800/src/atari800
```

Lo stesso fork emula anche la **VEBRA** (Versatile Embedded Blitter Retro
Adapter): la stessa scheda con il bitstream `blit-0.1` (`fpga-vera/blit-0.1`:
schermo fisso 640×480 1 bpp, desktop grigio all'accensione, blitter 2D a
`$D11B-$D11D`). È la stessa scheda PBI, avviata con `-vebra` al posto di
`-verax16`: vedere [La scheda VEBRA](#la-scheda-vebra).

# Prerequisiti

## Compilare l'emulatore

```sh
cd ../atari800
./autogen.sh
./configure --enable-pbi-verax16
make
cd -
```

L'emulazione della VERA è in `src/pbi_verax16.c` (registri, FX, audio, SPI)
e `src/vera_video.c` (rendering). Senza `--enable-pbi-verax16` le opzioni
`-verax16` non esistono. La VEBRA non richiede altre opzioni: si compila con lo
stesso `--enable-pbi-verax16` (il suo blitter è in `src/vebra_blit.c`).

## ROM del sistema operativo Atari

Se atari800 è compilato con libcurl (`configure` attiva da solo la funzione
di download quando la trova) e non è configurato nessun file ROM del
sistema operativo, all'avvio **scarica le ROM da Internet**: preleva
`http://www.emulators.com/freefile/pcxf380.zip` (PC Xformer 3.8), estrae i
file `.rom` in `../atari800/src/rom/`, li usa (OS XL e BASIC originali
Atari) e ne scrive i percorsi in `../atari800/src/.atari800.cfg`. Da quel
momento non li scarica più.

atari800 legge `.atari800.cfg` dalla cartella dell'eseguibile prima di
`~/.atari800.cfg`: una volta creato `../atari800/src/.atari800.cfg`,
lanciando `../atari800/src/atari800` il file `~/.atari800.cfg` non viene
più letto.

Per usare AltirraOS e Altirra BASIC integrati, senza download, compilare
con:

```sh
./configure --enable-pbi-verax16 --disable-download
```

e lasciare vuoti i percorsi `ROM_OS_*` nel file di configurazione.

## Compilare ROM, driver e dischi di test

Strumenti richiesti: `cc65` (`ca65`, `ld65`, `cl65`), `dir2atr`, `python3`.

```sh
make            # ROM, driver VERA*.SYS, programmi di test, immagini disco
```

Prodotti principali:

| File | Contenuto |
|---|---|
| `vera_pbi_handler.rom` | ROM handler PBI, 2 KB (avvio in 80×60) |
| `VERA4030.SYS`, `VERA8030.SYS`, `VERA8060.SYS` | driver in RAM per 40×30, 80×30, 80×60 |
| `disk1-runcpm.atr` | DOS 2.0S, `RUNCPM.COM`, `VERA8030.SYS` |
| `disk2-veratests-40x30.atr` | `TEST4`, `TESTGS4`, `TESTMAZ4`, `TESTMTX4`, `TESTRMT`, `VERA4030.SYS` |
| `disk2-veratests-80x30.atr` | `TEST8`, `TESTGS8`, `TESTMAZ8`, `TESTMTX8`, `TESTRMT`, `VERA8030.SYS` |
| `disk2-veratests-80x60.atr` | `TEST6`, `TESTGS6`, `TESTMAZ6`, `TESTMTX6`, `TESTRMT`, `VERA8060.SYS` |
| `disk3-standalone.atr` | `TESTFX`, `TESTIRQ`, `TESTPLR` + `DEMO.VTM` (test senza driver) |
| `disk4-rmtio.atr` | `TESTRIO` con autorun MyPicoDos e i file di prova |
| `disk6-vebra.atr` | DOS 2.0S e `TESTBLIT.COM` come `AUTORUN.SYS`: parte all'avvio (per `-vebra`) |

I programmi `TESTn`/`TESTGSn`/`TESTMAZn`/`TESTMTXn` dei dischi `disk2`
contengono già il driver della loro risoluzione (`n` = 4: 40×30,
8: 80×30, 6: 80×60).

# Il comando di base

```sh
$EMU -xl -pal -nopatch -verax16 -verax16-rom vera_pbi_handler.rom \
     disk3-standalone.atr
```

- `-verax16` inserisce la scheda; `-verax16-rom` indica la ROM handler.
- `-xl` (800XL) o `-xe` (130XE): il driver richiede una macchina XL/XE.
- `-pal` o `-ntsc`: i test devono passare in entrambi.
- `-nopatch`: nessuna patch SIO ad alta velocità, l'I/O su disco va alla
  velocità seriale reale (il dispositivo H: resta attivo). Per renderlo
  permanente impostare `ENABLE_SIO_PATCH=0` in `~/.atari800.cfg`.
- L'ultimo argomento è il disco in `D1:`; altri `.atr` vanno in `D2:`, `D3:`...

L'emulatore mostra due uscite: lo schermo ANTIC/GTIA normale e lo schermo
della VERA (VGA 640×480).

## Avviare un programma dal DOS 2.0S

I dischi avviano il DOS 2.0S. Dal menu del DUP:

1. premere `L` (BINARY LOAD);
2. scrivere il nome del file, per esempio `TESTFX.COM`, e premere Return.

## Avviare un programma senza disco

`-run` carica un eseguibile direttamente dal file system dell'host:

```sh
$EMU -xl -pal -nopatch -verax16 -verax16-rom vera_pbi_handler.rom \
     -run TESTIRQ.COM
```

# Opzioni

## Opzioni della scheda VeraX16

| Opzione | Significato |
|---|---|
| `-verax16` | attiva la scheda (alias `--use-verax16`) |
| `-verax16-rom F` | ROM handler, 2 KB a `$D800-$DFFF` |
| `-verax16-pbi-id N` | bit del dispositivo PBI 0-7 (default 7, maschera `$80`) |
| `-verax16-config-ms N` | tempo di configurazione dell'FPGA dopo l'accensione, bus non pilotato nel frattempo (default 100); `0` = la scheda tiene il RESET dell'Atari fino a CONFIG_DONE |
| `-verax16-debuglevel N` | livello di log (default 0) |
| `-verax16-psg-volume N` | livello del PSG VERA in percento, 0-400 (default 100 = una voce forte come un canale POKEY a volume 15) |
| `-verax16-sdcard F` | immagine SD grezza (per esempio da `dd`) esposta tramite la SPI della VERA |

## Opzioni della scheda VEBRA

| Opzione | Significato |
|---|---|
| `-vebra` | attiva la VEBRA al posto della VeraX16 (alias `--use-vebra`); con `-vebra` e `-verax16` insieme vince la VEBRA |
| `-vebra-rom F` | ROM handler della VEBRA, per esempio `vebra_pbi_handler.rom` (default: nessuna; `VERAX16_ROM` non viene usata) |
| `-vebra-pbi-id N`, `-vebra-config-ms N`, `-vebra-debuglevel N`, `-vebra-scale N`, `-vebra-renderer R`, `-vebra-sdcard F` | uguali a `-verax16-…` |

Non c'è `-vebra-psg-volume`: il bitstream non ha audio. Nel file di
configurazione `VEBRA_ROM` è la ROM della VEBRA; ogni altra chiave `VEBRA_X`
è letta come `VERAX16_X`.

## Opzioni utili di atari800

| Opzione | Uso |
|---|---|
| `-xl`, `-xe` | macchina 800XL / 130XE |
| `-pal`, `-ntsc` | standard video |
| `-basic`, `-nobasic` | ROM BASIC attiva/disattiva |
| `-run F` | esegue un file COM/EXE/XEX/BAS |
| `-nopatch` | nessuna patch SIO ad alta velocità: temporizzazione seriale reale, H: funziona |
| `-nopatchall` | nessuna patch all'OS: temporizzazione seriale SIO reale (H: non funziona) |
| `-volume N` | volume di uscita 0-100 |
| `-stereo` | due POKEY |
| `-turbo` | massima velocità |
| `-netsio [porta]` | NetSIO per FujiNet-PC (default UDP 9997) |
| `-config F` | file di configurazione alternativo |

# Eseguire i singoli test

## TESTFX — coprocessore FX

```sh
$EMU -xl -pal -nopatch -verax16 -verax16-rom vera_pbi_handler.rom \
     disk3-standalone.atr
```

Dal DUP: `L`, `TESTFX.COM`. Verifica ogni registro FX e misura il throughput
di copia/riempimento della VRAM. Risultato atteso: **PASS 36, FAIL 0**.

## TESTIRQ — interrupt della VERA

```sh
$EMU -xl -pal  -nopatch -verax16 -verax16-rom vera_pbi_handler.rom \
     -run TESTIRQ.COM
$EMU -xl -ntsc -nopatch -verax16 -verax16-rom vera_pbi_handler.rom \
     -run TESTIRQ.COM
```

Verifica il gancio su `VIMIRQ`: VSYNC a 59,94 Hz, IRQ di riga, mascheramento
di AFLOW, catena verso l'OS e rimozione. Risultato atteso: **PASS 13,
FAIL 0**, sia in PAL sia in NTSC. Vedi `Documentation/VERA-IRQ.md`.

## TESTPLR — player VTM

```sh
$EMU -xl -pal -nopatch -volume 100 -verax16 -verax16-rom vera_pbi_handler.rom \
     disk3-standalone.atr
```

Dal DUP: `L`, `TESTPLR.COM`. Usare `-pal` o `-ntsc` secondo la frequenza per
cui è stato convertito il brano. `-volume 100` serve: il PSG della VERA è
basso al livello di mixer predefinito (oppure alzare `-verax16-psg-volume`).

## TEST / TESTGS / TESTMAZ / TESTMTX — driver e modi video

```sh
$EMU -xl -pal -nopatch -verax16 -verax16-rom vera_pbi_handler.rom \
     disk2-veratests-80x30.atr
```

Usare il disco della risoluzione da provare (`40x30`, `80x30`, `80x60`) e
avviare dal DUP `TEST8.COM`, `TESTGS8.COM`, `TESTMAZ8.COM`, `TESTMTX8.COM`
(cifra 4 o 6 sugli altri dischi): caricamento font, gradiente, scrolling,
demo labirinto e matrice.

## TESTRMT — player RMT su POKEY + VERA

Su tutti i dischi `disk2-veratests-*.atr`, non richiede `VERA.SYS`. Dal
DUP: `L`, `TESTRMT.COM`.

| Tasto | Uscita |
|---|---|
| `1` | solo POKEY |
| `2` | solo VERA |
| `3` | entrambi (default) |
| `4` | ibrido, solo RMT8: POKEY canali 1-4, VERA canali 5-8 |
| `S` | stereo VERA on/off |
| `ESC` | ferma ed esce |

## TESTRIO — musica durante l'I/O su disco

```sh
make disk4-rmtio.atr
$EMU -xl -pal -nopatchall -nobasic \
     -verax16 -verax16-rom vera_pbi_handler.rom disk4-rmtio.atr
```

Il disco avvia da solo `TESTRIO.COM` (autorun MyPicoDos). `-nopatchall` è
obbligatorio: senza, l'emulatore intercetta il SIO e non c'è temporizzazione
seriale reale. Atteso (PAL, loader RBL): ~720 byte/s, 0 errori, 0 tick persi.

## RUNCPM — terminale ANSI tramite FujiNet

Terminale 1, FujiNet-PC:

```sh
cd FujiNet/fujinet-pc-ATARI
./run-fujinet -c fnconfig.ini -s SD/
```

Attendere `### NetSIO stopped ###` nel log, poi nel terminale 2:

```sh
$EMU -xl -pal -nopatch -netsio -verax16 -verax16-rom vera_pbi_handler.rom
```

Dettagli in `README-fujinet.md`.

# La scheda VEBRA

La **VEBRA** è la stessa scheda (scheda PBI, FPGA a 25 MHz, registri a
`$D100-$D11F`, bit di selezione `$80` di `$D1FF`) con il bitstream `blit-0.1`
al posto della VERA 48.0.1. Per il software è una VERA con schermo fisso
640×480 1 bpp, un desktop grigio dipinto all'accensione e un blitter;
l'interfaccia di programmazione è in
`Documentation/VERA-BLIT-0.1-Programmers-Reference.md`.

Nell'emulatore è una *personalità* dello stesso dispositivo, non una seconda
scheda: porte di indirizzo, VRAM, SPI/SD, interrupt di VSync e di riga, sprite,
palette, latch PBI e RAMbo 256K sono quelli dell'emulazione della VeraX16. La
finestra VERA ha il titolo **VEBRA [A8]**.

## Avviarla

```sh
$EMU -xl -pal -nopatch -vebra -run TESTBLIT.COM
$EMU -xl -pal -nopatch -vebra -vebra-rom vebra_pbi_handler.rom -run TESTBLIT.COM
```

- Di default non viene caricata nessuna ROM handler: quella della VeraX16
  (`vera_pbi_handler.rom`) scrive testo sul layer 1 e coprirebbe il desktop,
  quindi con `-vebra` `VERAX16_ROM` del file di configurazione **non** è
  usata. Senza ROM la scheda è comunque selezionata e i suoi registri
  rispondono (il Math Pack resta a `$D800`).
- La ROM della VEBRA è `vebra_pbi_handler.rom` (`make vebra_pbi_handler.rom`,
  sorgente `vebra_pbi_handler.s`), si dà con `-vebra-rom F` o `VEBRA_ROM=F`.
  Come quella della VeraX16 non implementa nessuna funzione; all'avvio
  aspetta la scheda e il desktop, poi vi disegna sopra un banner: un riquadro
  bianco con testo nero 6×8 (nome, significato della sigla, e release,
  interfaccia e capacità lette dalla scheda). Con una scheda che non ha un
  bitstream blit, o senza scheda, fa solo tre beep.
- Partire a freddo (un emulatore nuovo, oppure `-run`): il desktop viene
  dipinto una sola volta, 2,3 ms dopo l'accensione, e `TESTBLIT` controlla lo
  stato che lascia nei registri del blitter. Il tasto RESET dell'Atari non lo
  ridipinge: la scheda ha solo il reset di accensione.
- I test che usano audio, FX o il driver testuale (`TESTFX`, `TESTPLR`,
  `TESTRMT`, `TEST*`) sono per la VeraX16.

Che cosa vede di diverso il software rispetto alla VeraX16:

| | VEBRA |
|---|---|
| Discovery | DCSEL 63 legge `'V',0,1,2`; DCSEL 62 legge `'B','L','I','T'`; DCSEL 61 legge interfaccia 1, capacità `$7F`, 23 registri (`vera_identify()`, `vera_detect_blit()` in `vera-tests/vera_detect.h`) |
| `$D11B-$D11D` | la finestra del blitter (indice, dati, controllo/stato) al posto dei registri audio |
| bit 3 di `IEN` / `ISR` | blit terminato (non AFLOW); si azzera scrivendo 1 |
| `DC_VIDEO` | video spento finché il desktop non è dipinto, poi layer 0 e VGA (`$11`); maschera di scrittura `$73`; il modo 1 (VGA) è l'unica uscita, ogni altro modo è video spento |
| FX | solo `FX_CTRL` (DCSEL 2, `$D109`): scritture trasparenti, hop a 16 bit, modo 4 bit |
| Audio | nessuno: PSG, PCM e AFLOW non esistono, l'emulatore non produce suono VERA |
| Sprite | il finder degli sprite impiega 3 clock per sprite invece di 1 |

## TESTBLIT — blitter, desktop, discovery, interrupt

```sh
$EMU -xl -pal -nopatch -vebra -run TESTBLIT.COM
```

Si compila con `make TESTBLIT.COM` (standalone, senza `VERA.SYS`). Controlla i
frame di discovery, il desktop e i registri che lascia, la finestra del
blitter (maschere, indice), i riempimenti di rettangoli con ogni tipo di
costante, il pattern 8×8, le copie con shift, lo scorrimento nei due versi,
le linee rette e oblique, una lista di comandi, BUSY e ABORT, e l'interrupt di
fine blit tramite l'hook `VIMIRQ` di `vera_irq.s`. Ogni sezione stampa il suo
nome; un errore stampa il controllo e i valori. Risultato atteso:
**PASS 86, FAIL 0**, in PAL e in NTSC. Alla fine il programma disegna una scena
nella finestra VEBRA: una finestra con ombra, barra del titolo a pattern e
casella di chiusura, icone, linee di ogni inclinazione e una selezione invertita
che le incrocia. Poi la finestra, con il suo contenuto, rimbalza contro i lati
dello schermo finché non si preme un tasto: il programma tiene in VRAM due
schermi e li alterna al VSYNC (`L0_TILEBASE`); in quello nascosto il blitter
copia la finestra spostata di pochi pixel e ridisegna il desktop scoperto con il
pattern al 50%, così ogni immagine mostrata è completa.

Dal disco il test parte da solo all'avvio (`TESTBLIT.COM` è il suo
`AUTORUN.SYS`; dopo l'ultimo tasto segue il menu del DUP):

```sh
$EMU -xl -pal -nopatch -vebra -vebra-rom vebra_pbi_handler.rom disk6-vebra.atr
```

Con `-nopatch` il disco viene letto alla velocità seriale reale: il risultato
compare dopo circa 30 secondi.

## Che cosa modella l'emulazione, e che cosa no

Il blitter è un port in C di `blitter.v` e `boot_desktop.v`, stato per stato
(`src/vebra_blit.c`, senza header di atari800), non una riscrittura delle
operazioni: dà lo stesso risultato per ogni operazione, usi sbagliati
compresi (sovrapposizione nel verso sbagliato, `M > L` in una linea), e lo
stesso numero di clock a 25 MHz dell'HDL, a meno di un clock.

- **Tempo.** Il clock VERA a 25 MHz deriva dai cicli della CPU Atari. Il
  motore avanza fino a *adesso* a ogni accesso a un registro VERA e a ogni
  riga di raster VERA, quindi BUSY, l'indice e la VRAM sono esatti quando il
  programma li guarda. Uno XOR 640×480 dura ~9,3 ms; il desktop 2,29 ms.
- **Nessuna contesa sulla RAM.** Le durate sono quelle della sola macchina a
  stati; sulla scheda la scansione video e la CPU si dividono la RAM e un blit
  è di qualche percento più lento. Gli accessi di CPU e blitter non sono
  intercalati dentro un clock.
- **Interrupt.** Il bit 3 di ISR è esatto quando si legge; la linea IRQ verso
  la CPU sale alla sincronizzazione successiva, al più una scanline Atari
  (~63 µs) in ritardo.
- **Immagine.** Ciò che scrive il blitter si vede dalla riga VERA successiva,
  non a metà riga.
- **Palette e attributi degli sprite.** La RAM sotto `$1FA00-$1FFFF` è
  separata da quella che il video legge lì: la CPU scrive entrambe, il blitter
  solo la RAM. L'emulatore ne tiene una copia ombra: le letture di `DATA0/1`
  vengono dall'ombra, le scritture del blitter lì non cambiano palette né
  sprite.
- **Lista di comandi.** Durante una lista il registro indice mostra già il
  valore finale; alla fine è uguale a quello della scheda.

### Verificare il solo motore del blitter

```sh
cd ../atari800
test/vebra/run.sh            # 8 semi × 2000 operazioni, più il desktop
```

Compila il motore con un harness su host e lo confronta con
`fpga-vera/blit-0.1/test/blit_model.c` di questo repository (si cambia con
`BLIT_MODEL`), operazione per operazione, scritture in RAM comprese.

# Risoluzione dei problemi

| Sintomo | Causa / rimedio |
|---|---|
| `ERROR: VeraX16 PBI card not found ($D100 not responding).` | manca `-verax16`: ogni test chiama `vera_require()` all'avvio |
| Tre beep dall'altoparlante della console all'avvio | la ROM non ha visto la VERA entro ~0,7 s; controllare `-verax16-config-ms` |
| Opzione `-verax16` sconosciuta | emulatore compilato senza `--enable-pbi-verax16` |
| VERA muta o molto bassa | aggiungere `-volume 100` o alzare `-verax16-psg-volume` |
| Un file è sul disco ma il DOS non lo elenca, o "0 FREE SECTORS" | bug di `dir2atr`; ricompilare con `make`, che esegue `vera-tests/tools/fix_atr_vtoc.py` |
| Errori SIO o velocità sbagliata in `TESTRIO` | manca `-nopatchall` |
| `ERROR: no VEBRA (blit-0.1) card found.` | manca `-vebra` (oppure è stato usato `-verax16`) |
| `FAIL [2] desktop` in `TESTBLIT` | l'emulatore non è partito a freddo: qualcosa ha già usato il blitter, o il programma è stato eseguito due volte; avviare un emulatore nuovo |
| La finestra VEBRA mostra un banner di testo (`VERA MODULE FW`) | è stata data la ROM handler della VeraX16 con `-vebra-rom` o `VEBRA_ROM`; scrive testo sopra il desktop |

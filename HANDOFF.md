# HANDOFF

Memoria committata per passare il lavoro tra computer e tra progetti diversi.
Chi riprende (persona o Claude) legge questo file per primo. Va aggiornato e
committato insieme al lavoro, a ogni commit che chiude un blocco.

Ultimo aggiornamento: 2026-12-17.

## Progetti in questo repo

1. **Atari PBI + VERA** (radice): handler PBI, `VERA.SYS`, programmi di prova
   in `vera-tests/`, fork di atari800 con VERA. Documenti: `README.md`,
   `DETAILED-PROJECT.md`. Questo progetto non e' stato toccato nell'ultima
   sessione.
   - Regola per l'emulatore: lanciare sempre atari800 con `-nopatch`.
2. **`fpga-vera/blit-0.1`** (nuovo, vedi sotto): bitstream VERA come
   acceleratore 2D per un window manager.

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
  dopo**, quando l'interfaccia e' stabile.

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

## Prossimi passi (in ordine)

1. Provare `out/blit.bin` su una scheda reale (pin e 32 registri invariati:
   `check_pins.py` lo garantisce sul sorgente, non sulla scheda).
2. Blitter a 1 bpp come master a priorita' piu' bassa in `vram_if.v`
   (CPU e video hanno priorita'): fill con pattern, copia rettangolare con
   shift al bit, maschere sui bordi, ROP a due ingressi, direzione per le
   sovrapposizioni, clipping. Comando: descrittori in VRAM e un registro GO
   (i registri liberi sono `$1B-$1D`; il banco DCSEL da' 64 gruppi da 4);
   IRQ "blit finito" sul bit audio liberato di IEN/ISR.
   Stima non misurata: ~600-1000 LC; copia a schermo intero ~1 ms contro
   ~300 ms di una CPU a 1 MHz.
3. Cursore: sprite hardware esistenti (4 bpp, cambio forma = cambio del
   puntatore, 2 byte); un cursore XOR richiede un'unita' dedicata.
4. Un modello C di riferimento del blitter, usato dai tre emulatori e da un
   testbench che lo confronta con l'HDL.
5. Poi: documentazione registri, emulatori.

## Comandi

    cd fpga-vera/blit-0.1
    ./build.sh                         # sintesi + place&route, ~5 min
    test/run.sh                        # tutti i test (top: ~4 min)
    python3 -I check_pins.py           # controllo hardware immutato

Strumenti (Debian 13): `yosys` 0.52, `nextpnr-ice40`, `icepack`, `iverilog`,
`python3`. Non serve Lattice Radiant.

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

- `fpga-vera/oss/`: script e shim della build open-source di 47.0.2/48.0.1
  (e `out/` con 16 MB di log). Non committato, e' lavoro dell'utente.
- `vera_pbi_handler.rom` risulta cancellato nell'albero di lavoro (prima di
  questa sessione). Non toccato.

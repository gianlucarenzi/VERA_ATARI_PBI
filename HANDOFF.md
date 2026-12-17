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
- Test (`test/run.sh [i2s|addr|top]`), stato dopo il taglio dell'FX:
  - `i2s`: PASS (identico a `dacif.v`, 20.000 cicli; non toccato).
  - `addr`: **FALLISCE**, 3 differenze su 600.000 cicli casuali contro
    48.0.1, solo nei flag nibble/4 bit/trasparenza di `ib_*` (indirizzi e dati
    uguali), su scritture a DATA1. Prima del taglio passava a 0. Da spiegare:
    errore mio nel taglio o caso non coperto dall'esclusione dell'area PSG.
    Il test e' stato adattato (ADDR1 sempre in modo normale).
  - `top`: **non rilanciato** dopo il taglio. Passava sul progetto del commit
    d95f296 (identita', registri, VRAM con auto-incremento, IRQ di vertical
    blank, 525 righe per quadro, tre righe di bitmap 640x480 1 bpp sui pin VGA).
- Risorse (Yosys 0.52 + nextpnr): 3598 LC su 5280 (68%), 17 EBR su 30,
  0 DSP, 4 SPRAM su 4 (erano 4049 LC prima del taglio).

**Aperto: il timing non chiude** (20,5 MHz contro 25, peggio dei 23,49 di
prima). `build.sh` per questo non scrive nessun `.bin`: nessun bitstream da
programmare. Il percorso di ADDR1 e' sparito con line draw/affine/poligoni;
ora il percorso critico (~48 ns) e' nello sprite renderer: uscita della RAM
`sprite_attr_ram`, una LUT, poi la catena di riporto di `ydiff` in
`sprite_renderer.v` (gia' in 48.0.1). nextpnr e' sensibile a seed e
piazzamento; un solo seed provato. Radiant chiude 48.0.1: non l'ho confrontato.

Non fatto: prova su scheda (mai programmata), blitter, cursore, emulatori,
documentazione dei registri.

## Prossimi passi (in ordine)

0. Spiegare le 3 differenze del test `addr` e rilanciare `top` sul progetto
   ridotto.
1. Chiudere il timing a 25 MHz. Ora il limite e' nello sprite renderer:
   registrare l'uscita di `sprite_attr_ram` e/o il calcolo di `ydiff`
   (un ciclo in piu' per sprite: verificare contro la tolleranza di riga),
   poi altri seed (`NEXTPNR_ARGS="--seed N" ./build.sh`, ~5 minuti l'uno).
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

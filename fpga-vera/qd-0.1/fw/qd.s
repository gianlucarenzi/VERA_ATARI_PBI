; qd.s - the QDE firmware of qd-0.1: QuickDraw in the data path of the board.
.include "qd_defs.s"
.include "qd_core.s"
.include "qd_rect.s"
.include "qd_line.s"
.include "qd_copy.s"
.include "qd_text.s"
.include "qd_box.s"
.include "qd_shape.s"
.include "qd_util.s"
.include "qd_poly.s"
.include "qd_rgn.s"
.include "qd_cmask.s"
.include "qd_sys.s"
.include "qd_pic.s"

; the opcode table: 128 entries, an unknown opcode is ignored
optab:
        .word h_nop,        h_init_port,   h_set_origin,  h_clip_rect     ; 00-03
        .word h_clip_rects, h_pen_size,    h_pen_mode,    h_pen_pat       ; 04-07
        .word h_back_pat,   h_pen_normal,  h_move_to,     h_move          ; 08-0B
        .word h_set_port,   h_save_port,   h_set_scratch, h_set_buffer    ; 0C-0F
        .word h_frame_rect, h_paint_rect,  h_erase_rect,  h_invert_rect   ; 10-13
        .word h_fill_rect,  h_frame_rrect, h_paint_rrect, h_erase_rrect   ; 14-17
        .word h_invert_rrect, h_frame_oval, h_paint_oval, h_erase_oval    ; 18-1B
        .word h_invert_oval, h_line_to,    h_line,        h_get_pixel     ; 1C-1F
        .word h_copy_bits,  h_copy_bits_ram, h_scroll_rect, h_move_rect, h_copy_mask, main, main, main   ; 20-27
        .word h_frame_poly, h_paint_poly, h_erase_poly, h_invert_poly, h_fill_poly, main, main, main   ; 28-2F
        .word h_text_font, h_text_face, h_text_mode, h_draw_char, h_draw_string, h_char_width, h_string_width, h_font_info   ; 30-37
        .word h_text_box, main, main, main, main, main, main, main        ; 38-3F
        .word h_sect_rect, h_union_rect, h_pt_in_rect, h_empty_rect, h_equal_rect, h_subtract_rect, h_offset_rect, h_inset_rect   ; 40-47
        .word main, main, main, main, main, main, main, main              ; 48-4F
        .word h_frame_arc, h_paint_arc, h_erase_arc, h_invert_arc, h_fill_arc, main, main, main   ; 50-57
        .word h_frame_rgn, h_paint_rgn, h_erase_rgn, h_invert_rgn, h_fill_rgn, h_pt_in_rgn, main, main   ; 58-5F
        .word main, main, main, main, main, main, main, main              ; 60-67
        .word h_cursor_pos, h_cursor_shape, h_cursor_show, h_video_colors, h_video_base, h_video_enable, h_irq, h_get_version   ; 68-6F
        .word h_rec_begin, h_rec_end, h_exec_list, main, main, main, main, main   ; 70-77
        .word main, main, main, main, main, main, h_sync,    h_echo       ; 78-7F

package org.mahoyo.port;

/** Manual saves use numbers 1–120, with zero-based UI pages and Steam filenames. */
final class ManualSlots {
    static final int PAGES=6, COLUMNS=5, ROWS=4, PER_PAGE=COLUMNS*ROWS, COUNT=PAGES*PER_PAGE;
    static int pageOf(int slot) { return (slot-1)/PER_PAGE; }
    private ManualSlots() {}
}

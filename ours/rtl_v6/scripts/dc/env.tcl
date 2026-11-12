# Existing server environment: syn/202009; TT / 0.9 V / 25 C.
# Reuse the SRAM DBs converted by job 119246 and previously checked in DC.
set STD_DBS [list [file join $env(HOME) libs tcbn28hpcplusbwp7t35p140tt0p9v25c.db]]
set SRAM_DB_DIR /projects/share/Shaoke_wang_SkeGS/v4/SkeGS_RTL_final_v4/build/sram_db/job_119246
set SRAM_DBS [list \
    [file join $SRAM_DB_DIR tsdn28hpcpuhdb128x64m4mwa_tt0p9v25c.db] \
    [file join $SRAM_DB_DIR tsdn28hpcpuhdb512x32m4mwa_tt0p9v25c.db]]
set ENV_SDC [file join [file dirname [file normalize [info script]]] io_constraints.tcl]
set ENABLE_CLOCK_GATING 0
set ICG_SETUP {}
set MAX_CORES 1
set POWER_ACTIVITY_TCL {}
set LIB_CORNER {TT 0.9V 25C}
# Full-chip production parameters only.
set TOP_PARAMETERS {}

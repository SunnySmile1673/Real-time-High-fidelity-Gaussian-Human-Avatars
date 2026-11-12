# Library Compiler entry for the same SRAM corner used by the v4 server.
set project_root [file normalize [file join [file dirname [info script]] ../..]]
set SRAM_LIBS {}
foreach macro {128x64 512x32} {
    set ip_name "tsdn28hpcpuhdb${macro}m4mwa_170a"
    lappend SRAM_LIBS [file join $project_root IP $ip_name NLDM "${ip_name}_tt0p9v25c.lib"]
}
set db_directory [file join $project_root build sram_db]
file mkdir $db_directory
cd $db_directory
source [file join $project_root scripts dc prepare_sram_db.tcl]
foreach macro {128x64 512x32} {
    set db [file join $db_directory "tsdn28hpcpuhdb${macro}m4mwa_tt0p9v25c.db"]
    if {![file isfile $db] || [file size $db] == 0} {error "Missing generated SRAM DB: $db"}
}
puts "SKEGS_SRAM_DB_DIR $db_directory"

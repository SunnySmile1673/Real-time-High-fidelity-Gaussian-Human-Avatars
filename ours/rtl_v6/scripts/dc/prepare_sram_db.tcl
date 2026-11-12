# External Library Compiler only. Set SRAM_LIBS to selected corner .lib files.
if {![info exists SRAM_LIBS] || [llength $SRAM_LIBS]!=2} {error "Select exactly two compatible SRAM Liberty files"}
foreach f $SRAM_LIBS {
 if {![file exists $f]} {error "Missing Liberty: $f"}
 read_lib $f
}
foreach_in_collection lib [get_libs *] {write_lib [get_object_name $lib] -format db -output "[get_object_name $lib].db"}

# 
# Usage: To re-create this platform project launch xsct with below options.
# xsct C:\Users\pog12\Documents\school\520\Design-Project-SPI-part2\spi_ctrl_soc_sjh_vitis\spi_ctrl_soc_plat\platform.tcl
# 
# OR launch xsct and run below command.
# source C:\Users\pog12\Documents\school\520\Design-Project-SPI-part2\spi_ctrl_soc_sjh_vitis\spi_ctrl_soc_plat\platform.tcl
# 
# To create the platform in a different location, modify the -out option of "platform create" command.
# -out option specifies the output directory of the platform project.

platform create -name {spi_ctrl_soc_plat}\
-hw {C:\Users\pog12\Documents\school\520\Design-Project-SPI-part2\spi_ctrl_soc_sjh\spi_ctrl_soc_wrapper.xsa}\
-proc {ps7_cortexa9_0} -os {standalone} -out {C:/Users/pog12/Documents/school/520/Design-Project-SPI-part2/spi_ctrl_soc_sjh_vitis}

platform write
platform generate -domains 
platform active {spi_ctrl_soc_plat}
domain active {zynq_fsbl}
bsp reload
bsp setdriver -ip spi_controller_0 -driver none -ver {}
bsp write
bsp reload
catch {bsp regenerate}
domain active {standalone_domain}
bsp reload
bsp setdriver -ip spi_controller_0 -driver none -ver {}
bsp write
bsp reload
catch {bsp regenerate}
platform generate

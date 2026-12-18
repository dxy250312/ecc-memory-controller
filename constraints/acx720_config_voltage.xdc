# Verified 2026-11-21 using the vendor material supplied by the user.
# ACX720-V2-SCH.pdf: PDF page 2, CFGBVS_0 (U8) tied to VCC3V3;
# PDF page 3, VCCO_0 (F12/T12) tied to VCC3V3.
# The early ACX720-SCH.pdf has the same connections on PDF pages 1/2.
# Applies to those XC7A35T-FGG484 original/V2 boards, not ACX735/V3/Gowin.
set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]

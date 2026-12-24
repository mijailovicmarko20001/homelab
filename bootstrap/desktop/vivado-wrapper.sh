#!/bin/sh
# Runbook 08: installed as the second user's ~/.local/bin/vivado, so `vivado` on the host starts
# Vivado inside the Ubuntu 18.04 container. Vivado aborts on locale names it doesn't know, such as
# the LC_CTYPE=UTF-8 a Mac's SSH client passes along, so it always gets a valid one here.
exec distrobox enter vivado -- env LC_ALL=en_US.UTF-8 "$HOME/Xilinx/Vivado/2020.1/bin/vivado" "$@"

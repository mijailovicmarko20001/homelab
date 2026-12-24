# Runbook 08: appended to the second user's ~/.profile. After a password login at the laptop's
# first console (tty1), start the desktop. SSH and X2Go logins have no XDG_VTNR, so they stay
# text-only. exec means logging out of XFCE also ends the console login. If the desktop ever
# fails to start, the second console (Ctrl+Alt+F2) still gives a plain shell.
if [ -z "${DISPLAY:-}" ] && [ "${XDG_VTNR:-}" = 1 ]; then
  exec startxfce4
fi

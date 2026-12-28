#!/bin/bash

# apt/setup.sh: converge apt packages to apt/packages.txt (#2558)
#
# PURPOSE: Install packages listed in apt/packages.txt that are missing
# WHEN TO RUN: Via ./setup-extras.sh (idempotent; safe to re-run)
#
# Never fails the parent setup and never uninstalls. Never prompts for a
# sudo password: without passwordless sudo it warns with the manual command.
# Logic lives in apt/packages.sh (install).

APT_PACKAGES_NONINTERACTIVE=1 bash "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/packages.sh" install
exit 0

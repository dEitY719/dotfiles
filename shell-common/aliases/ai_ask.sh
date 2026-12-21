#!/bin/sh
# shell-common/aliases/ai_ask.sh — dash-form names for functions/ai_ask.sh (#2587)

case $- in *i*) ;; *) [ -n "${DOTFILES_FORCE_INIT-}" ] || return 0 ;; esac

alias ai-ask='ai_ask'
alias ai-ask-help='ai_ask_help'

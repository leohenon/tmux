#!/bin/sh

. ./regress-common.inc

PATH=/bin:/usr/bin
TERM=screen
LC_ALL=C.UTF-8
export PATH TERM LC_ALL

[ -z "$TEST_TMUX" ] && TEST_TMUX=$(readlink -f ../tmux)
TMUX="$TEST_TMUX -LtestA$$ -f/dev/null"
trap 'stop_server $TMUX' 0
trap 'exit 1' 1 2 15

set -e

check()
{
	actual=$($TMUX display-message -p "$1")
	if [ "$actual" != "$2" ]; then
		printf '%s: expected [%s], got [%s]\n' "$1" "$2" "$actual" >&2
		exit 1
	fi
}

pane()
{
	$TMUX set -g history-limit "$3" \; new-window '' \; \
	    resize-window -x "$1" -y "$2"
}

input()
{
	printf '%b' "$1" | $TMUX display-message -I
}

rows()
{
	awk -v a="$1" -v b="$2" 'BEGIN {
		for (i = a; i <= b; i++) printf "row%02d\r\n", i
	}' | $TMUX display-message -I
}

$TMUX new-session -d -x12 -y5 'exec sleep 300' \; set -g status off \; \
    set -g window-size manual \; set -g mode-keys emacs
cursor='#{copy_cursor_line}:#{copy_cursor_x},#{copy_cursor_y}'
for keys in emacs vi; do
	pane 12 5 12
	$TMUX setw mode-keys "$keys"
	rows 0 13
	$TMUX copy-mode -r
	check "$cursor" ':0,4'
	$TMUX send -X history-top \; send -N7 -X cursor-down \; \
	    send -X scroll-middle \; send -X start-of-line \; \
	    send -N2 -X cursor-right \; send -X begin-selection
	check "$cursor" 'row07:2,2'
	$TMUX send q
	check '#{pane_in_mode}' 0

	rows 14 16
	$TMUX copy-mode -r
	check "$cursor" 'row07:2,2'
	check '#{selection_present}:#{scroll_position}' '0:8'
	rows 17 18
	$TMUX copy-mode -q \; copy-mode -r
	check "$cursor" 'row07:2,2'
	check '#{scroll_position}' 10

	$TMUX send q \; copy-mode
	check "$cursor" ':0,4'
	check '#{scroll_position}' 0
	$TMUX send -X history-top \; send -N2 -X cursor-right
	before=$($TMUX display -p "$cursor")
	$TMUX send -X copy-line-and-cancel \; copy-mode -r
	check "$cursor" "$before"
	$TMUX send q
	rows 19 32
	$TMUX copy-mode -r
	check "$cursor" ':0,4'
	$TMUX kill-window
done

pane 12 5 12
rows 0 12
input 'row13'
for action in copy-mode page-down-and-cancel; do
	$TMUX copy-mode -e \; send -X history-bottom \; send -X scroll-up \; \
	    send -X start-of-line
	check "$cursor:#{scroll_position}" 'row12:0,4:1'
	if [ "$action" = copy-mode ]; then
		$TMUX copy-mode -de
	else
		$TMUX send -X "$action"
	fi
	check '#{pane_in_mode}' 0
	$TMUX copy-mode -r
	check "$cursor:#{scroll_position}" 'row13:0,4:0'
	$TMUX send q
done

# Preserve the preferred column.
for action in page-up cancel copy-line-and-cancel copy-end-of-line-and-cancel; do
	pane 16 5 12
	input '0123456789AB\r\n123456789ABC\r\n23456789ABCD\r\n3456789ABCDE\r\nx\r\nLIVE'
	$TMUX copy-mode \; send -X history-top \; send -N3 -X cursor-down \; \
	    send -X start-of-line \; send -N6 -X cursor-right \; \
	    send -X cursor-down
	check "$cursor" 'x:1,4'
	if [ "$action" = page-up ]; then
		$TMUX send -X page-up
	else
		$TMUX send -N2 -X "$action" \; copy-mode -ru
	fi
	check "$cursor" '123456789ABC:6,1'
done

pane 16 5 12
$TMUX setw copy-mode-keep-column on
input '0123456789AB\r\nX\r\nLIVE'
for action in copy-selection-and-cancel append-selection-and-cancel \
    copy-pipe-and-cancel pipe-and-cancel; do
	$TMUX copy-mode \; send -X history-top \; send -X start-of-line \; \
	    send -N6 -X cursor-right \; send -X begin-selection \; send -X cursor-down
	check "$cursor:#{selection_present}" 'X:6,1:1'
	$TMUX send -X "$action"
	check '#{pane_in_mode}' 0
	$TMUX copy-mode -r
	check "$cursor:#{selection_present}" 'X:6,1:0'
	$TMUX send -X cancel
done

pane 12 5 12
rows 0 9
own=$($TMUX display -p '#{pane_id}')
$TMUX copy-mode \; send -X history-top \; send -X cursor-right \; send q
pane 8 4 12
input 'else'
other=$($TMUX display -p '#{pane_id}')
$TMUX select-window -t "$own" \; copy-mode -r -s "$other"
check "$cursor" 'else:4,0'
$TMUX kill-pane -t "$other" \; send q \; run-shell -t "$own" 'echo another view'
check '#{pane_mode}' 'view-mode'
$TMUX send q \; copy-mode -r
check "$cursor" 'row00:1,0'
$TMUX send -X cursor-right \; copy-mode -r
check "$cursor" 'row00:2,0'

pane 8 4 12
input 'SAVE\r\nB\r\nLIVE'
$TMUX copy-mode \; send -X history-top \; send -X start-of-line \; \
    resize-window -y6 \; resize-window -y4 \; send q \; copy-mode -r
check "$cursor" 'LIVE:4,2'

for when in before-exit after-exit; do
	pane 12 3 12
	input 'KEEP\r\nB\r\nLIVE'
	$TMUX copy-mode \; send -X history-top \; send -X start-of-line \; \
	    send -X cursor-right
	check "$cursor" 'KEEP:1,0'
	if [ "$when" = after-exit ]; then
		$TMUX send q
		input '\r\nNEW'
		want='NEW:3,2'
	else
		input '!'
		$TMUX send q
		want='LIVE!:5,2'
	fi
	$TMUX copy-mode -r
	check "$cursor" "$want"
done

pane 12 3 0
input 'A\r\nKEEP'
$TMUX copy-mode
input '\r\nNEW'
$TMUX send -X refresh-now \; send -X history-top \; send -X cursor-down \; \
    send -X start-of-line \; send -X cursor-right \; send q \; copy-mode -r
check "$cursor" 'KEEP:1,1'
$TMUX send q
input '\r\nMORE'
$TMUX copy-mode -r
check "$cursor" 'MORE:4,2'

pane 12 3 12
input 'HEAD\r\nKEEP\r\nA\r\nB\r\nLIVE\033[H'
$TMUX copy-mode \; send -X history-top \; send -X cursor-down \; \
    send -X start-of-line \; send -X cursor-right
check "$cursor" 'KEEP:1,1'
$TMUX send q \; resize-pane -T
input '\033[2;1HFAIL\033[3;1H\r\nN1\r\nN2'
$TMUX copy-mode -r
check "$cursor" 'N2:2,2'

for event in reset respawn exit; do
	pane 12 3 0
	$TMUX setw remain-on-exit on \; setw remain-on-exit-format DEAD \; \
	    respawn-pane -k "printf 'A\r\nKEEP\r\nLIVE\033]2;ready\007'; exec sleep 60"
	wait_for_output ready $TMUX display -p '#{pane_title}'
	$TMUX copy-mode \; send -X history-top \; send -X cursor-down \; \
	    send -X start-of-line \; send -X cursor-right \; send q
	want=':0,0'
	case $event in
	reset) $TMUX send -R ;;
	respawn) $TMUX respawn-pane -k 'exec sleep 60' ;;
	exit)
		kill -TERM "$($TMUX display -p '#{pane_pid}')"
		wait_for_text DEAD $TMUX capture-pane -p
		want='DEAD:0,2'
		;;
	esac
	$TMUX copy-mode -r
	check "$cursor" "$want"
done

pane 12 3 12
input 'PAST\r\nA\r\nKEEP\r\nLIVE'
$TMUX copy-mode \; send -X history-top \; send -X cursor-right \; send q
input '\033[?1049hX\r\nY\r\nZ\r\nW\033[?1049l'
$TMUX copy-mode -r
check "$cursor" 'PAST:1,0'
$TMUX send -N2 -X cursor-down \; send q
input '\033[?1049h\033[?1049l'
$TMUX copy-mode -r
check "$cursor" 'LIVE:4,2'

$TMUX send -X history-top \; send -X cursor-right \; send q \; clear-history \; \
    copy-mode -r
check "$cursor" 'LIVE:4,2'

exit 0

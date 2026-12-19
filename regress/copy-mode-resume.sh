#!/bin/sh

. ./regress-common.inc

PATH=/bin:/usr/bin
TERM=screen
LC_ALL=C.UTF-8
export PATH TERM LC_ALL

[ -z "$TEST_TMUX" ] && TEST_TMUX=$(readlink -f ../tmux)
TMUX="$TEST_TMUX -LtestA$$ -f/dev/null"
TMUX2="$TEST_TMUX -LtestB$$ -f/dev/null"
trap 'stop_servers' 0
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
	$TMUX set -g history-limit "$2" \; new-window '' \; \
	    resize-window -x16 -y "$1"
}

input()
{
	printf '%b' "$1" | $TMUX display-message -I
}

$TMUX new-session -d 'exec sleep 300' \; set -g status off \; \
    set -g window-size manual \; set -g mode-keys emacs
cursor='#{copy_cursor_line}:#{copy_cursor_x},#{copy_cursor_y}'
cursor=$cursor:'#{scroll_position}'

# Reset replaces a blank line with a different blank line.
$TMUX copy-mode \; send -X cursor-down \; send q \; send -R \; copy-mode -r
check "$cursor" ':0,0:0'

for keys in emacs vi; do
	# Collect history both while the copy is frozen and after leaving it.
	pane 5 4
	$TMUX setw mode-keys "$keys"
	input 'A\r\nB\r\nC\r\nDUP\r\nDUP\r\nDUP\r\nDUP\r\n'
	$TMUX copy-mode -r
	check "$cursor" ':0,4:0'
	$TMUX send -X top-line \; send -X cursor-down \; \
	    send -X start-of-line \; send -X cursor-right \; \
	    send -X begin-selection
	check "$cursor" 'DUP:1,1:0'
	input 'DUP\r\nDUP\r\n'
	$TMUX send q
	check '#{pane_in_mode}' 0
	input 'DUP\r\nDUP\r\n'
	$TMUX copy-mode -r
	check "$cursor" 'DUP:1,1:4'
	check '#{selection_present}' 0

	# Clamp the screen row at the top, then lose the row altogether.
	$TMUX copy-mode -q
	input 'DUP\r\n'
	$TMUX copy-mode -r
	check "$cursor" 'DUP:1,0:4'
	$TMUX send q
	input 'DUP\r\n'
	$TMUX copy-mode -r
	check "$cursor" ':0,4:0'

	# Typing at the prompt fills the old cursor cell and adds history.
	pane 3 8
	$TMUX setw mode-keys "$keys"
	input 'Q> '
	$TMUX copy-mode \; send q
	input 'seq 1 2\r\n1\r\n2\r\nQ> '
	$TMUX copy-mode -r
	check "$cursor" 'Q> seq 1 2:3,0:1'

	# The old line end disappears while copy mode is frozen.
	pane 3 8
	$TMUX setw mode-keys "$keys"
	input 'abcdefghij'
	$TMUX copy-mode
	input '\033[1;3H\033[K\033[2;1HLIVE'
	$TMUX send q \; copy-mode -r
	check "$cursor" 'LIVE:4,1:0'

	# Copy commands may move the cursor internally before exiting.
	pane 4 8
	$TMUX setw mode-keys "$keys"
	input '0123456789\r\nx\r\nabcdefghij\r\nLIVE'
	$TMUX copy-mode \; send q \; copy-mode -r
	check "$cursor" 'LIVE:4,3:0'
	$TMUX send q
	short=1
	[ "$keys" = emacs ] || short=0
	for action in cancel copy-line-and-cancel \
	    copy-end-of-line-and-cancel; do
		$TMUX copy-mode
		check "$cursor" 'LIVE:4,3:0'
		$TMUX send -X top-line \; send -X start-of-line \; \
		    send -N6 -X cursor-right \; send -X cursor-down
		check "$cursor" "x:$short,1:0"
		$TMUX send -N2 -X "$action"
		check '#{pane_in_mode}' 0
		$TMUX copy-mode -r
		check "$cursor" "x:$short,1:0"
		$TMUX send -X cursor-down
		check "$cursor" 'abcdefghij:6,2:0'
		$TMUX send q
	done
done

# Start in older history, then collect lines on either side of exit.
pane 3 8
input '0\r\n1\r\nSAVE\r\n3\r\n4\r\n5\r\n6\r\n7\r\n8\r\n9\r\n'
$TMUX copy-mode \; send -X history-top \; send -N2 -X cursor-down \; \
    send -X cursor-right
check "$cursor" 'SAVE:1,2:8'
input '10\r\n'
$TMUX send q
input '11\r\n'
$TMUX copy-mode -r
check "$cursor" 'SAVE:1,0:8'
$TMUX send q
input '12\r\n'
$TMUX copy-mode -r
check "$cursor" ':0,2:0'

# Copying a selection beyond EOL must not clamp the saved cursor.
pane 3 8
$TMUX setw copy-mode-keep-column on
input '0123456789\r\nx\r\nLIVE'
$TMUX copy-mode \; send -X top-line \; send -X start-of-line \; \
    send -N6 -X cursor-right \; send -X begin-selection \; send -X cursor-down
check "$cursor" 'x:6,1:0'
$TMUX send -X copy-selection-and-cancel \; copy-mode -r
check "$cursor" 'x:6,1:0'
check '#{selection_present}' 0

# A rectangle may extend past the vi cursor limit, unlike a new visit.
$TMUX send q \; setw mode-keys vi \; setw copy-mode-keep-column off
$TMUX copy-mode \; send -X top-line \; send -X start-of-line \; \
    send -N6 -X cursor-right \; send -X begin-selection \; \
    send -X rectangle-on \; send -X cursor-down
check "$cursor" 'x:6,1:0'
$TMUX send q \; copy-mode -r
check "$cursor" 'x:0,1:0'

# A foreign source must not replace the pane's own position.
pane 3 8
input 'OWN\r\nLIVE'
own=$($TMUX display -p '#{pane_id}')
$TMUX copy-mode \; send -X top-line \; send -X start-of-line \; send q
pane 3 8
input 'OTHER'
other=$($TMUX display -p '#{pane_id}')
$TMUX select-window -t "$own" \; copy-mode -r -s "$other"
check "$cursor" 'OTHER:5,0:0'
$TMUX kill-pane -t "$other" \; send q \; run -t "$own" 'echo view'
check '#{pane_mode}' 'view-mode'
$TMUX send q \; copy-mode -r -s "$own"
check "$cursor" 'OWN:0,0:0'

# Reentering copy mode must not reset the cursor.
$TMUX send -X cursor-right \; copy-mode -r
check "$cursor" 'OWN:1,0:0'
$TMUX clock-mode \; copy-mode -r
check "$cursor" 'OWN:1,0:0'
$TMUX copy-mode -q \; copy-mode -r
check "$cursor" 'OWN:1,0:0'

# Scroll the second DUP up or down within a region of identical rows.
for direction in up down; do
	pane 4 0
	input 'HEAD\r\nDUP\r\nDUP\r\nDUP'
	$TMUX copy-mode \; send -X cursor-up \; send -X start-of-line \; \
	    send -X cursor-right
	check "$cursor" 'DUP:1,2:0'
	if [ "$direction" = up ]; then
		input '\033[2;4r\033[4;1H\n\033[HLIVE'
		$TMUX send q \; copy-mode -r
		check "$cursor" 'DUP:1,1:0'
	else
		$TMUX send q
		input '\033[2;4r\033[2;1H\033M\033[HLIVE'
		$TMUX copy-mode -r
		check "$cursor" 'DUP:1,3:0'
	fi
done

# The top of the region moves into history, past an identical header.
pane 4 8
input 'DUP\r\nDUP\r\nDUP\r\nOLD'
$TMUX copy-mode \; send -X top-line \; send -X cursor-down \; \
    send -X start-of-line \; send -X cursor-right \; send q
input '\033[2;4r\033[4;1H\nLIVE'
$TMUX copy-mode -r
check "$cursor" 'DUP:1,0:1'

# Delete the whole scrolling region, replacing a blank with another blank.
pane 3 0
input 'HEAD\r\n\r\nLIVE'
$TMUX copy-mode \; send -X cursor-up
check "$cursor" ':0,1:0'
$TMUX send q
input '\033[2;3r\033[2;1H\033[2M\033[3;1H'
$TMUX copy-mode -r
check "$cursor" ':0,2:0'

# Refresh the snapshot, then pull history onto the screen.
pane 3 8
input 'HEAD\r\nKEEP\r\nAB'
$TMUX copy-mode
input '\r\nC\r\nLIVE\033[H'
$TMUX send -X refresh-now \; send -X top-line \; send -X start-of-line \; \
    send -X cursor-right
check "$cursor" 'AB:1,0:0'
$TMUX send q \; resize-pane -T \; copy-mode -r
check "$cursor" 'AB:1,2:0'

# Keep the saved column unless the line is shortened past it.
pane 3 8
input 'HEAD\r\nKEEP-old\r\nLIVE'
$TMUX copy-mode \; send -X cursor-up \; send -X start-of-line \; \
    send -X cursor-right \; send q
input '\033[2;6Hnew\033[3;5H'
$TMUX copy-mode -r
check "$cursor" 'KEEP-new:1,1:0'
input '\033[2;2HX\033[K\033[3;5H'
$TMUX send q \; copy-mode -r
check "$cursor" 'KX:1,1:0'
input '\033[2;2H\033[K\033[3;5H'
$TMUX send q \; copy-mode -r
check "$cursor" 'LIVE:4,2:0'

# Vertical motion can land on the second column of a wide character.
pane 3 8
input 'HEAD\r\nA界bc\r\nLIVE'
$TMUX copy-mode \; send -X start-of-line \; send -N2 -X cursor-right \; \
    send -X cursor-up \; send q \; copy-mode -r
check "$cursor" 'A界bc:2,1:0'
$TMUX send q
input '\033[2;2H語\033[3;5H'
$TMUX copy-mode -r
check "$cursor" 'A語bc:2,1:0'

# Clear history or reflow, even if the saved cell still looks the same.
for event in clear ed3 resize; do
	pane 3 8
	input 'PAST\r\nHEAD\r\nKEEP-HERE\r\nLIVE'
	$TMUX copy-mode \; send -X cursor-up \; send -X start-of-line
	check "$cursor" 'KEEP-HERE:0,1:0'
	case $event in
	clear) $TMUX clear-history ;;
	ed3)
		input '\033[3J'
		check '#{pane_in_mode}' 1
		$TMUX send q ;;
	resize) $TMUX send q \; resize-window -x6 \; resize-window -x16 ;;
	esac
	check '#{pane_in_mode}' 0
	$TMUX copy-mode -r
	check "$cursor" 'LIVE:4,2:0'
done

# Do not confuse normal and alternate screen rows.
pane 3 8
input 'HEAD\r\nKEEP\r\nLIVE'
alt='\033[?1049h\033[2;1HKEEP\033[HALT'
$TMUX copy-mode \; send -X cursor-up \; send -X start-of-line \; send q
input "$alt\033[?1049l"
$TMUX copy-mode -r
check "$cursor" 'KEEP:0,1:0'
$TMUX send q
input "$alt"
$TMUX copy-mode -r
check "$cursor" 'ALT:3,0:0'
$TMUX send -X cursor-down \; send -X start-of-line \; send -X cursor-right \; \
    send q \; copy-mode -r
check "$cursor" 'KEEP:1,1:0'
$TMUX send q
input "\033[?1049l$alt"
$TMUX copy-mode -r
check "$cursor" 'ALT:3,0:0'

# Mouse selection must start in the live view, not in saved scrollback.
pane 6 32
awk 'BEGIN {
	for (i = 0; i < 23; i++)
		printf "%srow%02d-abc", i ? "\r\n" : "", i
}' | $TMUX display-message -I
$TMUX set -g mouse on \; set -s set-clipboard off \; \
    set -s copy-command '' \; bind -n MouseDrag1Pane copy-mode -rM
$TMUX2 new-session -d -x16 -y6 'exec sleep 60' \; set -g status off \; \
    respawn-pane -k "$TMUX attach"
wait_for_clients 1 $TMUX
$TMUX copy-mode \; send -X history-top \; send q
wait_for_text row19-abc $TMUX2 capture-pane -p
$TMUX2 send -l "$(printf '\033[<0;2;3M\033[<32;9;3M')"
wait_for_output 1 $TMUX display -p '#{selection_active}'
$TMUX2 send -l "$(printf '\033[<0;9;3m')"
wait_for_output 0 $TMUX display -p '#{pane_in_mode}'
wait_for_output ow19-ab $TMUX show-buffer

exit 0

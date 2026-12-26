.pragma library

// A bash script that runs the command in "$1" and passes on no more of what it writes than so many bytes; its
// exit status is that of the command. Quickshell reads what is there when the program ends, so the two `head`
// are waited for, but no more than .4 s: what the command leaves running, like a browser, keeps the output open,
// and without `stdbuf` head would keep what it has to itself until then.
// Stopped with a signal, it still hands over what was said until then.
function script(output, errors) {
    return "exec 8> >(trap '' TERM; exec stdbuf -o0 head -c " + output + "); a=$!; exec 9> >(trap '' TERM; exec stdbuf -o0 head -c " + errors + " >&2); b=$!; trap : TERM\n"
        + "( eval \"$1\"\n) >&8 2>&9 8>&- 9>&-; s=$?; exec 8>&- 9>&-\n"
        + "for ((i = 0; i < 20; i++)); do kill -0 $a 2>/dev/null || kill -0 $b 2>/dev/null || break; sleep .02; done; exit $s"
}

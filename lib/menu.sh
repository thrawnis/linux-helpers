# shellcheck shell=bash
# Terminal checklist, pure bash so it works on a bare install.

PROFILE_DEFAULT_REL=.config/linux-helpers/profile

run_menu() {
    [[ -t 0 && -t 1 ]] || die "Not a terminal. Use --run, --profile or --gui."
    local n=${#TASK_IDS[@]} cur=0 top=0 i id key rest msg=""
    local -a sel=() why=()
    for ((i = 0; i < n; i++)); do
        sel[i]=0
        why[i]=$(task_unavailable "${TASK_IDS[i]}")
    done
    local profile="$TARGET_HOME/$PROFILE_DEFAULT_REL"
    trap 'tput cnorm 2>/dev/null' EXIT
    tput civis 2>/dev/null

    while true; do
        local rows height count=0
        rows=$(tput lines 2>/dev/null || echo 24)
        height=$((rows - 7)); ((height < 5)) && height=5
        ((cur < top)) && top=$cur
        ((cur >= top + height)) && top=$((cur - height + 1))
        for ((i = 0; i < n; i++)); do ((count += sel[i])); done

        printf '\033[H\033[2J'
        printf 'Linux Helpers: %s, desktop: %s%s\n' "$DISTRO_NAME" "$DESKTOP" "$( ((LH_DRY)) && echo '  [DRY RUN]')"
        printf 'space toggle  a all/none  c category  d dry-run  s save  l load  enter run  q quit\n\n'
        for ((i = top; i < n && i < top + height; i++)); do
            id=${TASK_IDS[i]}
            local mark=" " ptr=" " extra=""
            ((sel[i])) && mark=x
            ((i == cur)) && ptr=">"
            [[ -n ${why[i]} ]] && mark=- extra=" (${why[i]})"
            printf '%s [%s] %-12.12s %s%s\n' "$ptr" "$mark" "${TASK_CAT[$id]}" "${TASK_TITLE[$id]}" "$extra"
        done
        printf '\n%d selected (%d/%d) %s\n' "$count" $((cur + 1)) "$n" "$msg"
        msg=""

        IFS= read -rsn1 key || break
        if [[ $key == $'\033' ]]; then
            read -rsn2 -t 0.05 rest || rest=""
            case $rest in '[A') key=k ;; '[B') key=j ;; *) key="" ; continue ;; esac
        fi
        case $key in
            k) ((cur > 0)) && ((cur--)) ;;
            j) ((cur < n - 1)) && ((cur++)) ;;
            " ") [[ -z ${why[cur]} ]] && sel[cur]=$((1 - sel[cur])) ;;
            a)
                local on=1
                for ((i = 0; i < n; i++)); do ((sel[i])) && on=0; done
                for ((i = 0; i < n; i++)); do
                    sel[i]=0
                    [[ $on == 1 && -z ${why[i]} && ${TASK_BULK[${TASK_IDS[i]}]} == 1 ]] && sel[i]=1
                done
                ((on)) && msg="(risky and input-needing tasks stay off; tick them yourself)" ;;
            c)
                local cat=${TASK_CAT[${TASK_IDS[cur]}]} on=0
                for ((i = 0; i < n; i++)); do
                    id=${TASK_IDS[i]}
                    [[ ${TASK_CAT[$id]} == "$cat" && -z ${why[i]} && ${TASK_BULK[$id]} == 1 ]] && ((!sel[i])) && on=1
                done
                for ((i = 0; i < n; i++)); do
                    id=${TASK_IDS[i]}
                    [[ ${TASK_CAT[$id]} == "$cat" && -z ${why[i]} && ${TASK_BULK[$id]} == 1 ]] && sel[i]=$on
                done ;;
            d) LH_DRY=$((1 - LH_DRY)) ;;
            s)
                mkdir -p "$(dirname "$profile")"
                for ((i = 0; i < n; i++)); do ((sel[i])) && echo "${TASK_IDS[i]}"; done >"$profile"
                msg="Saved to $profile" ;;
            l)
                if [[ -r $profile ]]; then
                    for ((i = 0; i < n; i++)); do
                        sel[i]=0
                        [[ -z ${why[i]} ]] && grep -qx "${TASK_IDS[i]}" "$profile" && sel[i]=1
                    done
                    msg="Loaded $profile"
                else
                    msg="No saved profile at $profile"
                fi ;;
            q) tput cnorm 2>/dev/null; return 0 ;;
            "")
                local ids=()
                for ((i = 0; i < n; i++)); do ((sel[i])) && ids+=("${TASK_IDS[i]}"); done
                ((${#ids[@]})) || { msg="Nothing selected"; continue; }
                tput cnorm 2>/dev/null
                printf '\033[H\033[2J'
                run_tasks "${ids[@]}"
                return ;;
        esac
    done
}

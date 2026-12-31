# shellcheck shell=bash
# Terminal checklist, pure bash so it works on a bare install.

PROFILE_DEFAULT_REL=.config/linux-helpers/profile

run_menu() {
    [[ -t 0 && -t 1 ]] || die "Not a terminal. Use --run, --profile or --gui."
    local n=${#TASK_IDS[@]} cur=0 top=0 i id key rest msg=""
    local -a sel=() why=() items=() already=()
    # Checklist first, then the one-off tools.
    mapfile -t items < <(display_order)
    for id in "${TASK_IDS[@]}"; do ((TASK_TOOL[$id])) && items+=("$id"); done
    for ((i = 0; i < n; i++)); do
        sel[i]=0
        why[i]=$(task_unavailable "${items[i]}")
    done
    [[ -z ${LH_UPDATE_MSG:-} ]] || msg="(${LH_UPDATE_MSG%%$'\n'*})"
    echo "Checking what is already set up..."
    load_installed
    for ((i = 0; i < n; i++)); do
        already[i]=" "
        task_done "${items[i]}" && already[i]="✓"
    done
    local profile="$TARGET_HOME/$PROFILE_DEFAULT_REL"
    trap 'tput cnorm 2>/dev/null' EXIT
    tput civis 2>/dev/null

    while true; do
        local rows height count=0
        rows=$(tput lines 2>/dev/null || echo 24)
        height=$((rows - 11)); ((height < 5)) && height=5
        ((cur < top)) && top=$cur
        ((cur >= top + height)) && top=$((cur - height + 1))
        for ((i = 0; i < n; i++)); do ((count += sel[i])); done

        printf '\033[H\033[2J'
        printf 'Linux Helpers: %s, desktop: %s%s\n' "$DISTRO_NAME" "$DESKTOP" "$( ((LH_DRY)) && echo '  [DRY RUN]')"
        printf 'space toggle  a all/none  c category  d dry-run  s save  l load  r revert  q quit\n'
        printf 'enter: run ticked items, or the tool [>] under the cursor.  ✓ = already set up\n\n'
        for ((i = top; i < n && i < top + height; i++)); do
            id=${items[i]}
            local mark=" " ptr=" " extra=""
            ((sel[i])) && mark=x
            ((TASK_TOOL[$id])) && mark='>'
            ((i == cur)) && ptr=">"
            [[ -n ${why[i]} ]] && mark=- extra=" (${why[i]})"
            printf '%s %s [%s] %-12.12s %s%s\n' "$ptr" "${already[i]}" "$mark" "${TASK_CAT[$id]}" "${TASK_TITLE[$id]}" "$extra"
        done
        printf '\n%d selected (%d/%d) %s\n' "$count" $((cur + 1)) "$n" "$msg"
        # what the highlighted item does, in at most two lines
        local cols line
        cols=$(tput cols 2>/dev/null || echo 80)
        local about=${TASK_ABOUT[${items[cur]}]:-}
        [[ -z $about ]] || printf '%s' "$about" | fold -s -w $((cols - 4)) | head -2 |
            while IFS= read -r line || [[ -n $line ]]; do printf '\e[1;36m┃ %s\e[0m\n' "$line"; done
        msg=""

        IFS= read -rsn1 key || break
        if [[ $key == $'\033' ]]; then
            read -rsn2 -t 0.05 rest || rest=""
            case $rest in '[A') key=k ;; '[B') key=j ;; *) key="" ; continue ;; esac
        fi
        case $key in
            k) ((cur > 0)) && ((cur--)) ;;
            j) ((cur < n - 1)) && ((cur++)) ;;
            " ")
                if ((TASK_TOOL[${items[cur]}])); then msg="Press Enter to run a tool"
                elif [[ -z ${why[cur]} ]]; then sel[cur]=$((1 - sel[cur])); fi ;;
            a)
                local on=1
                for ((i = 0; i < n; i++)); do ((sel[i])) && on=0; done
                for ((i = 0; i < n; i++)); do
                    sel[i]=0
                    [[ $on == 1 && -z ${why[i]} && ${TASK_BULK[${items[i]}]} == 1 ]] && sel[i]=1
                done
                ((on)) && msg="(risky and input-needing tasks stay off; tick them yourself)" ;;
            c)
                local cat=${TASK_CAT[${items[cur]}]} on=0
                for ((i = 0; i < n; i++)); do
                    id=${items[i]}
                    [[ ${TASK_CAT[$id]} == "$cat" && -z ${why[i]} && ${TASK_BULK[$id]} == 1 ]] && ((!sel[i])) && on=1
                done
                for ((i = 0; i < n; i++)); do
                    id=${items[i]}
                    [[ ${TASK_CAT[$id]} == "$cat" && -z ${why[i]} && ${TASK_BULK[$id]} == 1 ]] && sel[i]=$on
                done ;;
            d) LH_DRY=$((1 - LH_DRY)) ;;
            r)
                id=${items[cur]}
                can_revert "$id" || { msg="Nothing to revert for this item"; continue; }
                tput cnorm 2>/dev/null
                printf '\033[H\033[2J'
                if confirm "Put '${TASK_TITLE[$id]}' back to the default?"; then
                    LH_REVERT=1 run_tasks "$id"
                    read -rp $'\nPress Enter to return to the menu ' _
                    already[cur]=" "
                    task_done "$id" && already[cur]="✓"
                fi
                tput civis 2>/dev/null ;;
            s)
                mkdir -p "$(dirname "$profile")"
                for ((i = 0; i < n; i++)); do ((sel[i])) && echo "${items[i]}"; done >"$profile"
                msg="Saved to $profile" ;;
            l)
                if [[ -r $profile ]]; then
                    for ((i = 0; i < n; i++)); do
                        sel[i]=0
                        [[ -z ${why[i]} && ${TASK_TOOL[${items[i]}]} == 0 ]] && grep -qx "${items[i]}" "$profile" && sel[i]=1
                    done
                    msg="Loaded $profile"
                else
                    msg="No saved profile at $profile"
                fi ;;
            q) tput cnorm 2>/dev/null; return 0 ;;
            "")
                id=${items[cur]}
                if ((TASK_TOOL[$id])); then
                    [[ -n ${why[cur]} ]] && { msg="${why[cur]}"; continue; }
                    tput cnorm 2>/dev/null
                    printf '\033[H\033[2J'
                    run_tasks "$id"
                    read -rp $'\nPress Enter to return to the menu ' _
                    tput civis 2>/dev/null
                    continue
                fi
                local ids=()
                for ((i = 0; i < n; i++)); do ((sel[i])) && ids+=("${items[i]}"); done
                ((${#ids[@]})) || { msg="Nothing selected"; continue; }
                tput cnorm 2>/dev/null
                printf '\033[H\033[2J'
                run_tasks "${ids[@]}"
                return ;;
        esac
    done
}

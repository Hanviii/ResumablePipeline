
#!/usr/bin/env bash

# ============================================
# RESUMABLE MULTI-STAGE DATA PROCESSING PIPELINE
# Windows Git Bash + macOS
# ============================================

set -Eeuo pipefail
export LC_ALL=C

# 1. CONFIGURATION

INPUT_DIR="${1:-input}"
OUTPUT_DIR="${2:-output}"

CHECKPOINT_DIR="$OUTPUT_DIR/checkpoints"
LOG_DIR="$OUTPUT_DIR/logs"

STAGES=(
    stage_trim
    stage_uppercase
    stage_number
)

CURRENT_STAGE_DIR=""
CURRENT_CHECKPOINT_TEMP=""

# 2. CREATE DIRECTORIES

mkdir -p "$INPUT_DIR"
mkdir -p "$OUTPUT_DIR"
mkdir -p "$CHECKPOINT_DIR"
mkdir -p "$LOG_DIR"

# 3. LOGGING

log_message() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" |
        tee -a "$LOG_DIR/pipeline.log"
}

# 4. SHA-256 CHECKSUM FOR FILES

file_checksum() {
    if command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print $1}'
    elif command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    else
        echo "SHA-256 utility not found!" >&2
        return 1
    fi
}

# 5. SHA-256 CHECKSUM FOR TEXT

hash_stdin() {
    if command -v shasum >/dev/null 2>&1; then
        shasum -a 256 | awk '{print $1}'
    elif command -v sha256sum >/dev/null 2>&1; then
        sha256sum | awk '{print $1}'
    else
        echo "SHA-256 utility not found!" >&2
        return 1
    fi
}

# 6. GENERATE DIRECTORY SIGNATURE

directory_signature() {

    local directory="$1"
    local file
    local hash
    local combined=""

    local files=("$directory"/*.txt)

    for file in "${files[@]}"; do

        [[ -f "$file" ]] || continue

        hash=$(file_checksum "$file")

        combined+="$hash  $(basename "$file")"$'\n'

    done

    printf '%s' "$combined" | hash_stdin
}

# 7. STAGE 1: REMOVE WHITESPACE

stage_trim() {

    local input="$1"
    local output="$2"

    awk '{
        sub(/^[ \t]+/, "")
        sub(/[ \t]+$/, "")
        print
    }' "$input" > "$output"
}

# 8. STAGE 2: UPPERCASE

stage_uppercase() {

    local input="$1"
    local output="$2"

    tr '[:lower:]' '[:upper:]' \
        < "$input" > "$output"
}

# 9. STAGE 3: LINE NUMBERING

stage_number() {

    local input="$1"
    local output="$2"

    awk '{printf "%6d. %s\n", NR, $0}' \
        "$input" > "$output"
}

# 10. CLEANUP AND SIGNAL HANDLING

cleanup() {

    local status=$?

    if [[ $status -ne 0 ]]; then

        log_message "Pipeline failed or interrupted."

        if [[ -n "$CURRENT_STAGE_DIR" &&
              -d "$CURRENT_STAGE_DIR" ]]; then

            rm -rf "$CURRENT_STAGE_DIR"

            log_message "Incomplete stage output removed."
        fi

        if [[ -n "$CURRENT_CHECKPOINT_TEMP" ]]; then
            rm -f "$CURRENT_CHECKPOINT_TEMP"
        fi

        log_message "Previous successful stages preserved."
    fi

    exit "$status"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# 11. INPUT VALIDATION

shopt -s nullglob

INPUT_FILES=("$INPUT_DIR"/*.txt)

if [[ ${#INPUT_FILES[@]} -eq 0 ]]; then
    echo "ERROR: No input text files found!"
    exit 1
fi

log_message "Pipeline started."
log_message "Total input files: ${#INPUT_FILES[@]}"

# 12. EXECUTE PIPELINE

previous_directory="$INPUT_DIR"

stage_index=0

for stage in "${STAGES[@]}"; do

    stage_index=$((stage_index + 1))

    stage_id=$(printf "%02d" "$stage_index")

    stage_name="stage_${stage_id}_${stage#stage_}"

    stage_directory="$OUTPUT_DIR/$stage_name"

    checkpoint_file="$CHECKPOINT_DIR/${stage_id}.checkpoint"

    stage_log="$LOG_DIR/${stage_name}.log"

    log_message "Checking $stage_name"

    # Calculate input checksum.

    input_signature=$(directory_signature "$previous_directory")

    # 13. CHECK WHETHER STAGE IS ALREADY COMPLETED.

    if [[ -f "$checkpoint_file" &&
          -d "$stage_directory" ]]; then

        saved_input=$(sed -n '1p' "$checkpoint_file")

        saved_output=$(sed -n '2p' "$checkpoint_file")

        current_output=$(directory_signature "$stage_directory")

        if [[ "$saved_input" == "$input_signature" &&
              "$saved_output" == "$current_output" ]]; then

            log_message "$stage_name already completed."

            log_message "Skipping this stage."

            previous_directory="$stage_directory"

            continue
        fi

        log_message "Checkpoint validation failed."

    fi

    # 14. PREPARE STAGE.

    rm -rf "$stage_directory"

    rm -f "$checkpoint_file"

    mkdir -p "$stage_directory"

    CURRENT_STAGE_DIR="$stage_directory"

    log_message "Executing $stage_name"

    processed=0

    STAGE_FILES=("$previous_directory"/*.txt)

    if [[ ${#STAGE_FILES[@]} -eq 0 ]]; then
        log_message "ERROR: No stage input files."
        exit 1
    fi

    # 15. PROCESS EACH FILE.

    for source_file in "${STAGE_FILES[@]}"; do

        filename=$(basename "$source_file")

        destination_file="$stage_directory/$filename"

        temporary_file=$(mktemp "$stage_directory/.tmp.XXXXXX")

        echo "Processing: $filename" >> "$stage_log"
        

        if "$stage" "$source_file" "$temporary_file" \
            >> "$stage_log" 2>&1; then

            # Atomic movement of completed output.

            mv -f "$temporary_file" "$destination_file"

            log_message "$filename processed successfully."

        else

            rm -f "$temporary_file"

            log_message "ERROR processing $filename."

            exit 1
        fi

        processed=$((processed + 1))

        # Optional interruption simulation.

        if [[ "${FAIL_STAGE:-}" == "$stage" &&
              $processed -eq 1 ]]; then

            log_message "Simulated failure at $stage."

            exit 1
        fi

    done

    # 16. VALIDATE OUTPUT.

    output_signature=$(directory_signature "$stage_directory")

    if [[ -z "$output_signature" ]]; then

        log_message "ERROR: Output validation failed."

        exit 1
    fi

    # 17. SAVE CHECKPOINT.

    CURRENT_CHECKPOINT_TEMP=$(mktemp "$CHECKPOINT_DIR/.checkpoint.XXXXXX")

    {
        printf '%s\n' "$input_signature"
        printf '%s\n' "$output_signature"
    } > "$CURRENT_CHECKPOINT_TEMP"

    # Atomic checkpoint movement.

    mv -f "$CURRENT_CHECKPOINT_TEMP" "$checkpoint_file"

    CURRENT_CHECKPOINT_TEMP=""

    log_message "$stage_name completed successfully."

    log_message "Checkpoint saved."

    CURRENT_STAGE_DIR=""

    previous_directory="$stage_directory"

done

# 18. FINAL SUMMARY.

{
    echo "===================================="
    echo "PIPELINE EXECUTION SUMMARY"
    echo "===================================="

    echo "Execution Date: $(date)"
    echo "Total Input Files: ${#INPUT_FILES[@]}"
    echo "Total Stages: ${#STAGES[@]}"
    echo "Status: SUCCESS"

    echo ""
    echo "Completed Stages:"

    for stage in "${STAGES[@]}"; do
        echo "$stage"
    done

    echo ""
    echo "Final Output Directory: $previous_directory"

    echo "===================================="

} > "$OUTPUT_DIR/final_summary.txt"

log_message "All stages completed successfully."

log_message "Final summary generated."

cat "$OUTPUT_DIR/final_summary.txt"

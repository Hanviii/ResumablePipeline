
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
AVAILABLE_STAGES=(
    stage_trim
    stage_uppercase
    stage_number
)
# Allow stages to be selected through an environment variable.
if [[ -n "${PIPELINE_STAGES:-}" ]]; then
    IFS=',' read -r -a STAGES <<< "$PIPELINE_STAGES"
else
    STAGES=("${AVAILABLE_STAGES[@]}")
fi
# Validate selected stages.
for stage in "${STAGES[@]}"; do
    case "$stage" in
        stage_trim|stage_uppercase|stage_number)
            ;;
        *)
            echo "ERROR: Invalid stage: $stage"
            exit 1
            ;;
    esac
done
if [[ ${#STAGES[@]} -eq 0 ]]; then
    echo "ERROR: No stages selected."
    exit 1
fi
CURRENT_STAGE_DIR=""
CURRENT_CHECKPOINT_TEMP=""
CURRENT_STAGE_BACKUP=""
CURRENT_STAGE_FINAL=""
CURRENT_STAGE_PUBLISHED=0
CURRENT_CHECKPOINT_FILE=""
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
    local backup_to_remove=""
    if [[ $status -ne 0 ]]; then
       log_message "Pipeline failed or interrupted."
        # Remove incomplete temporary output.
        if [[ -n "$CURRENT_STAGE_DIR" &&
              -d "$CURRENT_STAGE_DIR" ]]; then

            rm -rf "$CURRENT_STAGE_DIR"
            log_message "Temporary stage output removed."
        fi
        # Roll back newly published output.
        if [[ "$CURRENT_STAGE_PUBLISHED" -eq 1 &&
              -n "$CURRENT_STAGE_FINAL" ]]; then

            rm -rf "$CURRENT_STAGE_FINAL"
        fi
        # Restore previously completed output.
        if [[ -n "$CURRENT_STAGE_BACKUP" &&
              -d "$CURRENT_STAGE_BACKUP" ]]; then
            if [[ -n "$CURRENT_STAGE_FINAL" ]]; then
                mv "$CURRENT_STAGE_BACKUP" "$CURRENT_STAGE_FINAL"
                log_message "Previous stage output restored."
            fi
        fi
        # Remove checkpoint temporary file.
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

case "$stage" in
    stage_trim)
        stage_id="01"
        stage_name="stage_01_trim"
        ;;
    stage_uppercase)
        stage_id="02"
        stage_name="stage_02_uppercase"
        ;;
    stage_number)
        stage_id="03"
        stage_name="stage_03_number"
        ;;
esac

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

# Create a temporary working directory.

CURRENT_STAGE_FINAL="$stage_directory"

CURRENT_STAGE_BACKUP=""

CURRENT_STAGE_PUBLISHED=0

CURRENT_CHECKPOINT_FILE="$checkpoint_file"

# Remove an invalid or outdated checkpoint.


# Create temporary working directory.

CURRENT_STAGE_DIR=$(mktemp -d "$OUTPUT_DIR/.${stage_name}.tmp.XXXXXX")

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

        destination_file="$CURRENT_STAGE_DIR/$filename"

        temporary_file=$(mktemp "$CURRENT_STAGE_DIR/.tmp.XXXXXX")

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

    output_signature=$(directory_signature "$CURRENT_STAGE_DIR")

    if [[ -z "$output_signature" ]]; then

        log_message "ERROR: Output validation failed."

        exit 1
    fi
    # Preserve existing output until new output is ready.

if [[ -d "$stage_directory" ]]; then

    CURRENT_STAGE_BACKUP=$(mktemp -d "$OUTPUT_DIR/.${stage_name}.backup.XXXXXX")

    rmdir "$CURRENT_STAGE_BACKUP"

    mv "$stage_directory" "$CURRENT_STAGE_BACKUP"

fi

# Move completed temporary directory into final location.

if ! mv "$CURRENT_STAGE_DIR" "$stage_directory"; then

    if [[ -n "$CURRENT_STAGE_BACKUP" ]]; then
        mv "$CURRENT_STAGE_BACKUP" "$stage_directory"
        CURRENT_STAGE_BACKUP=""
    fi

    exit 1

fi

# Mark new output as published.

CURRENT_STAGE_PUBLISHED=1

CURRENT_STAGE_DIR=""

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
    # Mark the stage transaction as committed.

    backup_to_remove="$CURRENT_STAGE_BACKUP"

    CURRENT_STAGE_BACKUP=""
    CURRENT_STAGE_PUBLISHED=0
    CURRENT_STAGE_FINAL=""
    CURRENT_CHECKPOINT_FILE=""
    CURRENT_STAGE_DIR=""

    # Remove old backup after successful checkpoint creation.

    if [[ -n "$backup_to_remove" ]]; then
        rm -rf "$backup_to_remove"
    fi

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

# Resumable Pipeline

A UNIX-based resumable data processing pipeline implemented using Bash scripting.

## Features
- Multi-stage data processing
- Input validation
- Data normalization
- Checkpoint-based execution
- Pipeline logging
- Resume execution from the last successful checkpoint

## Pipeline Stages
1. Trim: Removes unnecessary whitespace.
2. Uppercase: Converts text to uppercase.
3. Number: Adds sequential numbering to records.

## Technologies
- Bash Shell Scripting
- UNIX Commands
- Make

## Execution
Run using:

    bash pipeline.sh

## Project Structure
- input/: Input records
- pipeline.sh: Main pipeline script
- pipeline_backup.sh: Backup script
- demo_output/: Successful execution evidence
- demo_resume/: Resume execution evidence
- live_demo_output/: Live demonstration output

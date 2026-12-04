#!/bin/bash
exec "$(/usr/bin/dirname "$(/usr/bin/readlink -f "$0")")/open-note.sh" --today "$@"

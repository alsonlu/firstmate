#!/usr/bin/env bash
STATE=$(cd "$(dirname "$0")" && pwd)
FM_HOME=$(dirname "$STATE")
export FM_HOME
export FM_STATE_OVERRIDE=$FM_HOME/state
export FM_DATA_OVERRIDE=$FM_HOME/data
export FM_CONFIG_OVERRIDE=$FM_HOME/config
exec "$FM_HOME/bin/fm-contributions.sh" poll

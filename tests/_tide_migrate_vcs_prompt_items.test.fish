# RUN: %fish %s
# Simulate a package-managed upgrade: the new Tide functions are installed,
# but Fisher's _tide_init_update event was never emitted.
_tide_test_save_universals

set -U tide_left_prompt_items pwd git jj status
set -U tide_right_prompt_items time jj

# Starting an interactive shell must migrate before the first prompt.
fish -i -c '
    fish_prompt >/dev/null
    echo left: (string join " " -- $tide_left_prompt_items)
    echo right: (string join " " -- $tide_right_prompt_items)
    echo cached left: (string join " " -- $_tide_left_items)
    echo cached right: (string join " " -- $_tide_right_items)
' </dev/null 2>/dev/null
# CHECK: left: pwd vcs status
# CHECK: right: time vcs
# CHECK: cached left: pwd vcs status
# CHECK: cached right: time vcs

# The next shell must leave the migrated items unchanged.
fish -i -c '
    fish_prompt >/dev/null
    echo left: (string join " " -- $tide_left_prompt_items)
    echo right: (string join " " -- $tide_right_prompt_items)
' </dev/null 2>/dev/null
# CHECK: left: pwd vcs status
# CHECK: right: time vcs

# A global set in config.fish hides the universal, so the global has to be
# migrated in every shell. The background --refresh starts its own fish that
# rereads the config, and must not cache the old items again. A vendor conf.d
# file stands in for config.fish, so the test never writes to the config dir.
set -l data_dir (mktemp -d)
mkdir -p $data_dir/fish/vendor_conf.d
echo 'set -g tide_left_prompt_items pwd git status' >$data_dir/fish/vendor_conf.d/items.fish
set -lx XDG_DATA_DIRS $data_dir

fish -i -c '
    fish_prompt >/dev/null
    echo global: (string join " " -- $tide_left_prompt_items)
    echo cached: (string join " " -- $_tide_left_items)
' </dev/null 2>/dev/null
# CHECK: global: pwd vcs status
# CHECK: cached: pwd vcs status

fish -c '
    _tide_remove_unusable_items --refresh
    echo refreshed: (string join " " -- $_tide_left_items)
' </dev/null 2>/dev/null
# CHECK: refreshed: pwd vcs status
command rm -r $data_dir

_tide_test_restore_universals

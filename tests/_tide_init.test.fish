# RUN: %fish %s

# The dev-branch warning has to find the plugin through `fisher list`: Fisher 5
# no longer sets $_fisher_plugins.
set -e _fisher_plugins

function sleep
end

function _warned
    _tide_init_update | string match -q '*plttn/tide is a development branch*' && echo warned || echo silent
end

function fisher
    echo jorgebucaran/fisher
    echo Plttn/Tide
end
_warned # CHECK: warned

function fisher
    echo jorgebucaran/fisher
    echo plttn/tide@v7
end
_warned # CHECK: silent

# Installed by something other than Fisher. Erasing also stops fish from
# autoloading the real one again.
functions --erase fisher
functions --query fisher || echo no fisher # CHECK: no fisher
_warned # CHECK: silent

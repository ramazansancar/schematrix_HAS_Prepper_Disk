# shellcheck shell=bash disable=SC2034  # services.sh içine alınır / sourced by services.sh
# IIAB haritası (osm-vector-maps): /maps → /library/www/osm-vector-maps/viewer
# IIAB map (osm-vector-maps): /maps → /library/www/osm-vector-maps/viewer
label_tr="Harita"; label_en="Map"; url="/maps"
check(){ [ -d /library/www/osm-vector-maps/viewer ]; }

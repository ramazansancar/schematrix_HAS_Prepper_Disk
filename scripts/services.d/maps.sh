# shellcheck shell=bash disable=SC2034  # services.sh içine alınır / sourced by services.sh
# IIAB haritası /maps: yeni IIAB Maps (/library/www/maps) ya da eski osm-vector-maps.
# IIAB map at /maps: the newer IIAB Maps (/library/www/maps) or the older osm-vector-maps.
label_tr="Harita"; label_en="Map"; url="/maps"
check(){ [ -f /library/www/maps/index.html ] || [ -d /library/www/osm-vector-maps/viewer ]; }
# Diskteki gerçek boyut, internetsiz de bilinir / real size on disk, known without internet
size(){ for d in /library/www/maps /library/www/osm-vector-maps; do [ -d "$d" ] && { du -sbL "$d" | cut -f1; return; }; done; }

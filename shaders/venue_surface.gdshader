// A venue surface (scripts/boardgen_venue.gd): the kit's tiling set or a flat tone, grime, and the room's own light (venue_common).
shader_type spatial;
render_mode unshaded, fog_disabled;

#include "res://shaders/venue_common.gdshaderinc"
VENUE_VARYINGS

void vertex() {
	VENUE_VERTEX
}

void fragment() {
	ALBEDO = venue_albedo(UV, v_pos, v_nrm) * venue_light(UV2, v_pos, v_nrm);
}

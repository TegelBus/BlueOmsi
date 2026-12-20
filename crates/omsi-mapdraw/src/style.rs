//! How the maps look. BlueOmsi has one look for both settings: a police control-room map -
//! dark blue land, roads in slate blue with a bright edge, dark houses, a bright blue route -
//! shared by the small map, the city map and the launcher's picture.

use omsi_ui::Color;

#[derive(Clone, Copy, Debug)]
pub struct Palette {
    /// The land outside the map's tiles and its plain ground.
    pub land: Color,
    pub grass: Color,
    pub forest: Color,
    pub field: Color,
    pub paved_land: Color,
    pub sand: Color,
    pub water: Color,
    /// Carriageways: the surface and its edge; pavements; yards and car parks.
    pub road: Color,
    pub road_edge: Color,
    pub foot: Color,
    pub area: Color,
    /// The paint on the roads: lane lines, crossings, arrows; yellow lines.
    pub lane_paint: Color,
    pub lane_amber: Color,
    /// Houses: the roof, the wall facing the light and the one turned from it, the shadow.
    pub roof: Color,
    pub roof_edge: Color,
    pub wall_lit: Color,
    pub wall_dark: Color,
    pub shadow: Color,
    pub tree: Color,
    pub tree_edge: Color,
    /// Railways (Google's way: a grey band with white dashes) and tram tracks.
    pub rail: Color,
    pub rail_dash: Color,
    pub tram: Color,
    /// The route and its edge, the part already driven.
    pub route: Color,
    pub route_edge: Color,
    pub driven: Color,
    /// The cards over the map and their texts.
    pub card: Color,
    pub card_text: Color,
    pub card_dim: Color,
    pub label: Color,
    pub label_halo: Color,
    /// The ground's contour lines (the terrain view).
    pub contour: Color,
}

const fn hex(v: u32) -> Color {
    Color::hex(v)
}

pub const LIGHT: Palette = Palette {
    land: hex(0x0b1322),
    grass: hex(0x0c1824),
    forest: hex(0x0e1d26),
    field: hex(0x101925),
    paved_land: hex(0x111827),
    sand: hex(0x151a25),
    water: hex(0x0a2746),
    road: hex(0x283858),
    road_edge: hex(0x3d5c98),
    foot: hex(0x18223a),
    area: hex(0x141e31),
    lane_paint: hex(0x4b6aa6),
    lane_amber: hex(0xa8852f),
    roof: hex(0x1a2640),
    roof_edge: hex(0x2b406e),
    wall_lit: hex(0x18233a),
    wall_dark: hex(0x10182a),
    shadow: Color::rgba(0, 0, 0, 0.35),
    tree: hex(0x112c2a),
    tree_edge: hex(0x173b36),
    rail: hex(0x394560),
    rail_dash: hex(0x0b1322),
    tram: hex(0x394560),
    route: hex(0x3a9bff),
    route_edge: hex(0x0d4cb8),
    driven: hex(0x283c62),
    card: Color::rgba(6, 10, 20, 0.94),
    card_text: hex(0xeef3ff),
    card_dim: hex(0x8ea0c4),
    label: hex(0x9fb3da),
    label_halo: Color::rgba(4, 8, 16, 0.9),
    contour: Color::rgba(60, 110, 200, 1.0),
};

pub const DARK: Palette = Palette {
    land: hex(0x0b1322),
    grass: hex(0x0c1824),
    forest: hex(0x0e1d26),
    field: hex(0x101925),
    paved_land: hex(0x111827),
    sand: hex(0x151a25),
    water: hex(0x0a2746),
    road: hex(0x283858),
    road_edge: hex(0x3d5c98),
    foot: hex(0x18223a),
    area: hex(0x141e31),
    lane_paint: hex(0x4b6aa6),
    lane_amber: hex(0xa8852f),
    roof: hex(0x1a2640),
    roof_edge: hex(0x2b406e),
    wall_lit: hex(0x18233a),
    wall_dark: hex(0x10182a),
    shadow: Color::rgba(0, 0, 0, 0.35),
    tree: hex(0x112c2a),
    tree_edge: hex(0x173b36),
    rail: hex(0x394560),
    rail_dash: hex(0x0b1322),
    tram: hex(0x394560),
    route: hex(0x3a9bff),
    route_edge: hex(0x0d4cb8),
    driven: hex(0x283c62),
    card: Color::rgba(6, 10, 20, 0.94),
    card_text: hex(0xeef3ff),
    card_dim: hex(0x8ea0c4),
    label: hex(0x9fb3da),
    label_halo: Color::rgba(4, 8, 16, 0.9),
    contour: Color::rgba(60, 110, 200, 1.0),
};

pub fn palette(light: bool) -> &'static Palette {
    if light { &LIGHT } else { &DARK }
}

/// Traffic on a road: free (the route's own blue), slow, heavy, standing.
pub const TRAFFIC: [Color; 4] = [hex(0x2f7cf6), hex(0xff9f0a), hex(0xff453a), hex(0xa4161a)];

/// Which way the shadows fall, per metre of height (world, x east, y north): the light comes
/// from the north-west, as on a printed map lit from its top left corner.
pub const SHADOW_DIR: [f32; 2] = [0.34, -0.28];

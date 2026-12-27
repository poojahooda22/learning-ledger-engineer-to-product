# References: Uber H3 spatial index and nearest driver search

Saved 2026-12-27 for the teardown product-teardowns/2026-12-27-uber-h3-nearest-driver-spatial-index.md

## Primary (Uber and H3 project)

- Isaac Brodsky, "H3: Uber's Hexagonal Hierarchical Spatial Index", Uber Engineering Blog, June 2018.
  https://www.uber.com/blog/h3/
  Keepers: hexagons have one center-to-neighbor distance (squares two, triangles three); minimizes quantization error as users move; grid built on icosahedron faces with gnomonic projection; 12 pentagons at the vertices placed in water via Buckminster Fuller orientation; 122 base cells, ~10 per face; 16 resolutions; each finer resolution is one seventh the area (aperture 7); locations indexed to a 64 bit H3 id; surge computed by supply and demand in hexagons per city.

- H3 docs, "Tables of Cell Statistics Across Resolutions".
  https://h3geo.org/docs/core-library/restable/
  Keepers: resolution 0 average area 4,357,449.4 km2; resolution 9 edge ~0.2 km (area ~0.1 km2); resolution 15 area ~0.9 m2, edge ~0.5 m. Values vary by H3 version and earth model.

- H3 docs, "H3 Cell Index" (bit layout).
  https://h3geo.org/docs/library/index/cell
  Keepers: 64 bit cell index: 1 reserved bit, 4 bit mode (mode 1 = cell, 2 = directed edge, 4 = vertex), 3 reserved bits, 4 bit resolution (0-15), 7 bit base cell (0-121), then 3 bits per digit (0-6) for resolutions 1 to 15; unused digits set to 7. Parent = truncate low digits.

- H3 docs, grid traversal (gridDisk / kRing).
  https://h3geo.org/docs/api/traversal/
  Keepers: k-ring 0 = origin; ring 1 = origin plus 6 neighbors (7 cells); each ring k adds 6k cells; disk size ~1 + 3k(k+1); output can contain zeros where the disk crosses a pentagon; "safe" slow path vs "fast" path that can fail near a pentagon.

- H3 open source library (C core plus bindings), uber/h3.
  https://github.com/uber/h3
  Keepers: latToCell is a pure function (no stored state); internal neighbor walk uses IJK coordinates with base-cell rotation; pentagon special cases live in algos.c / coordijk.c.

## Cross checks (secondary)

- Oracle Spatial, SDO_UTIL.H3_HEX_EDGELEN reference (edge length by resolution).
  https://docs.oracle.com/en/database/oracle/oracle-database/26/spatl/sdo_util-h3_hex_edgelen.html
- Esri ArcGIS Business Analyst, "Understand hexagons" (resolution 0 area cross check 4,357,449.4 km2).
  https://doc.esri.com/en/arcgis-business-analyst/latest/web/understand-hexagons.html

## Fact vs inference line

CONFIRMED: grid design (resolutions, 122 base cells, 12 pentagons, aperture 7, 64 bit id, hexagon rationale, surge uses hexagons). INFERENCE (standard spatial-index pattern, Uber has not published the exact live code path): the cell-id-to-driver-set hash map, moving a driver between cell buckets on each GPS report, the "same cell, no write" saving, gridDisk candidate fetch for nearest-driver, and sharding by coarse parent cell.

Note: in the 2026-12-27 session the pages above could be read only through search excerpts; direct fetch was blocked by the network policy.

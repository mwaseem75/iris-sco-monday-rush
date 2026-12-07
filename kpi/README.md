KPI definitions in the JSON form the SCO KPI service accepts, one per file, named after the KPI.
The install script creates each one, or updates it if it already exists, after the cubes are built.

The `value` the service returns for a percentage is rounded up to a whole number. For exact
figures divide `details.rawValue` by `details.baseValue`.

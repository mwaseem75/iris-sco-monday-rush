KPI definitions in the JSON form the SCO KPI service accepts, one per file, named after the KPI.
The install script creates each one, or updates it if it already exists, after the cubes are built.

`MR_SupplierOnTimePct` is the other side of `MR_SupplierLateVsRequested`: delivered shipments that did not arrive late,
so the two raw counts add up to the same base. Its thresholds run the other way (higher is better).

The `value` the service returns for a percentage is rounded up to a whole number. For exact
figures divide `details.rawValue` by `details.baseValue`.

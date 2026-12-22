id   = "unifi-mongo"
name = "unifi-mongo"
type = "csi"

plugin_id = "synology"

capacity_min = "5GiB"
capacity_max = "10GiB"

capability {
  access_mode     = "single-node-writer"
  attachment_mode = "file-system"
}

mount_options {
  fs_type     = "btrfs"
  # nodiscard: the LUNs have space reclamation off, so dionysus turns every
  # discard into a write of zeros that frees nothing.
  mount_flags = ["noatime", "nodiscard"]
}

parameters {
  location = "/volume1"
}

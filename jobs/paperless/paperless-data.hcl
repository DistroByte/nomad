id          = "paperless"
name        = "paperless"
type        = "csi"
external_id = "e122c2c8-7346-4372-b43b-881b0f463920"
plugin_id   = "synology"

capacity_min = "12GiB"
capacity_max = "15GiB"

capability {
  access_mode     = "single-node-writer"
  attachment_mode = "file-system"
}

#mount/fstab options https://linux.die.net/man/8/mount
mount_options {
  fs_type     = "btrfs"
  # nodiscard: the LUNs have space reclamation off, so dionysus turns every
  # discard into a write of zeros that frees nothing.
  mount_flags = ["noatime", "nodiscard"]
}

#if you have multiple storage pools and/or volumes, specify where to mount the container volume/LUN or else it'll just pick one for you
parameters {
  location = "/volume1"
}

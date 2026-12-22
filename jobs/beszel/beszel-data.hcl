id          = "beszel"
name        = "beszel"
external_id = "ab3f102d-5d2c-4553-b90e-5ec5235849a4"
type        = "csi"
plugin_id   = "synology"

capacity_min = "2GiB"
capacity_max = "4GiB"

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

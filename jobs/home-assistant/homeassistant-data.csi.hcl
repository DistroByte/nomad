id          = "homeassistant"
name        = "homeassistant"
type        = "csi"
external_id = "354bd5f9-c03c-4b21-aa4c-0150616d57e2"
plugin_id   = "synology"

capacity_min = "12GiB"
capacity_max = "15GiB"

capability {
  access_mode = "single-node-writer"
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


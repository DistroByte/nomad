id          = "vaultwarden"
name        = "vaultwarden"
type        = "csi"
external_id = "ebdd4c83-9731-425e-be47-4754ea4d61ad"
plugin_id   = "synology"

capacity_min = "10GiB"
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

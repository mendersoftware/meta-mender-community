# Builds a Mender artifact for the tegra-rootfs-image update module.
#
# Unlike the stock "mender" image type this emits a module-image artifact with a
# payload type of tegra-rootfs-image, carrying two files: the rootfs and the
# UEFI capsule. Carrying the capsule in the artifact is what lets the module
# stage it without mounting the freshly written slot, which is what the
# switch-rootfs state script has to do today.
#
# The file itself keeps the canonical .mender extension. Only the payload type
# inside it differs, this is still an ordinary Mender artifact, and naming it
# anything else would break every script and upload step that expects one.
#
# Modelled on meta-mender's mender-artifact-uefi-capsule.bbclass, which does the
# same shape of thing for -T uefi-capsule, and likewise writes a .mender file
# from an image type not called "mender".

inherit image_types_mender_tegra

TEGRA_NATIVE_ARTIFACT_TYPE ?= "tegra-rootfs-image"

# The capsule that tegra-uefi-capsules built for this machine.
TEGRA_NATIVE_CAPSULE ?= "${DEPLOY_DIR_IMAGE}/tegra-bl.cap"

do_image_tegra_mender_native[depends] += " \
    mender-artifact-native:do_populate_sysroot \
    tegra-uefi-capsules:do_deploy \
"

IMAGE_TYPEDEP:tegra-mender-native = "${ARTIFACTIMG_FSTYPE}"

# Same name the stock "mender" type gives its artifact, which is the point.
TEGRA_NATIVE_ARTIFACT ?= "${IMAGE_NAME}${IMAGE_NAME_SUFFIX}.mender"

IMAGE_CMD:tegra-mender-native () {
    rootfs_img=${IMGDEPLOYDIR}/${IMAGE_NAME}${IMAGE_NAME_SUFFIX}.${ARTIFACTIMG_FSTYPE}

    if [ -z "${MENDER_ARTIFACT_NAME}" ]; then
        bbfatal "Need to define MENDER_ARTIFACT_NAME variable."
    fi

    if [ -z "${MENDER_DEVICE_TYPES_COMPATIBLE}" ]; then
        bbfatal "MENDER_DEVICE_TYPES_COMPATIBLE variable cannot be empty."
    fi

    # The same check as the stock mender image type: a rootfs that does not fit
    # the slot would only fail on the device, halfway through writing it.
    rootfs_size=$(stat -Lc %s $rootfs_img)
    calc_rootfs_size=$(expr ${MENDER_CALC_ROOTFS_SIZE} \* 1024)
    if [ $rootfs_size -gt $calc_rootfs_size ]; then
        bbfatal "Size of rootfs is greater than the calculated partition space ($rootfs_size > $calc_rootfs_size). This image won't fit on a device with the current storage configuration. Try reducing IMAGE_OVERHEAD_FACTOR if it is higher than 1.0, or raise MENDER_STORAGE_TOTAL_SIZE_MB if the device in fact has more storage."
    fi

    if [ ! -e "${TEGRA_NATIVE_CAPSULE}" ]; then
        bbfatal "TEGRA_NATIVE_CAPSULE (${TEGRA_NATIVE_CAPSULE}) does not exist. The" \
                "tegra-rootfs-image module needs the capsule in the artifact, since" \
                "applying it is what switches the boot slot."
    fi

    extra_args=""
    for dev in ${MENDER_DEVICE_TYPES_COMPATIBLE}; do
        extra_args="$extra_args -c $dev"
    done
    if [ -n "${MENDER_ARTIFACT_SIGNING_KEY}" ]; then
        extra_args="$extra_args -k ${MENDER_ARTIFACT_SIGNING_KEY}"
    fi

    # Artifact state scripts, deployed by recipes inheriting mender-state-scripts.
    # Same condition and flag as the stock mender image type. Recipes that deploy
    # scripts are not pulled in by this class: add them to
    # do_image_tegra_mender_native[depends] in the image or the distro, the way
    # the stock type does for do_image_mender.
    if [ -d "${DEPLOY_DIR_IMAGE}/mender-state-scripts" ]; then
        extra_args="$extra_args -s ${DEPLOY_DIR_IMAGE}/mender-state-scripts"
    fi

    # The MENDER_ARTIFACT_* depends and provides, and the provides for each update
    # module in the image, as the stock mender image type passes them.
    # apply_arguments and artifact_provides_modules_arguments come from
    # mender-artifactimg.bbclass and give nothing for an empty list.
    apply_arguments --artifact-name-depends "${MENDER_ARTIFACT_NAME_DEPENDS}"
    extra_args="$extra_args $cmd"
    apply_arguments --provides "${MENDER_ARTIFACT_PROVIDES}"
    extra_args="$extra_args $cmd"
    apply_arguments --provides-group "${MENDER_ARTIFACT_PROVIDES_GROUP}"
    extra_args="$extra_args $cmd"
    apply_arguments --depends "${MENDER_ARTIFACT_DEPENDS}"
    extra_args="$extra_args $cmd"
    apply_arguments --depends-groups "${MENDER_ARTIFACT_DEPENDS_GROUPS}"
    extra_args="$extra_args $cmd"
    artifact_provides_modules_arguments
    extra_args="$extra_args $cmd"

    # Provide rootfs-image.version, the same key the stock rootfs-image module
    # provides, so inventory and the server's already-installed check are
    # unchanged by switching schemes. --software-filesystem alone will not do:
    # it composes <filesystem>.<type>.version, which would yield
    # rootfs-image.tegra-rootfs-image.version. Set it explicitly instead.
    #
    # Provide rootfs-image.checksum too. mender-artifact adds it to rootfs-image
    # artifacts by itself, but not to module-image ones, and delta updates such
    # as mender-binary-delta depend on it to name the rootfs they apply to.
    rootfs_checksum=$(sha256sum $rootfs_img | cut -d' ' -f1)
    mender-artifact write module-image \
        -n ${MENDER_ARTIFACT_NAME} \
        -T ${TEGRA_NATIVE_ARTIFACT_TYPE} \
        $extra_args \
        -f $rootfs_img \
        -f ${TEGRA_NATIVE_CAPSULE} \
        --no-default-software-version \
        --no-default-clears-provides \
        --provides rootfs-image.version:${MENDER_ARTIFACT_NAME} \
        --provides rootfs-image.checksum:$rootfs_checksum \
        --clears-provides "rootfs-image.*" \
        ${MENDER_ARTIFACT_EXTRA_ARGS} \
        -o ${IMGDEPLOYDIR}/${TEGRA_NATIVE_ARTIFACT}

    # create_symlinks in image.bbclass makes the stable, timestamp-free symlink
    # for each type in IMAGE_FSTYPES, but it looks for <IMAGE_NAME>.<type> and
    # this type is not called "mender". It logs "Skipping symlink, source does
    # not exist" and moves on, so make the same relative symlink here. Without it
    # the artifact is only reachable under its timestamped name, which the stock
    # scheme does not ask of anyone.
    if [ -n "${IMAGE_LINK_NAME}" ]; then
        ln -sf ${TEGRA_NATIVE_ARTIFACT} ${IMGDEPLOYDIR}/${IMAGE_LINK_NAME}.mender
    fi
}

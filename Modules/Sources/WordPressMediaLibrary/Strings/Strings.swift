import Foundation

public enum Strings {
    public static let title = NSLocalizedString(
        "mediaLibrary.screen.title",
        value: "Media",
        comment: "Title for the Media Library V2 screen"
    )

    static let empty = NSLocalizedString(
        "mediaLibrary.empty.message",
        value: "No media yet",
        comment: "Message shown when the Media Library has no items"
    )

    static let errorRetry = NSLocalizedString(
        "mediaLibrary.error.retry",
        value: "Try again",
        comment: "Button label to retry loading after an error"
    )

    static let untitled = NSLocalizedString(
        "mediaLibrary.row.untitled",
        value: "(no title)",
        comment: "Placeholder shown for media items with no title"
    )

    static let searchPrompt = NSLocalizedString(
        "mediaLibrary.search.prompt",
        value: "Search media",
        comment: "Prompt for the Media Library search field"
    )

    static let filterMenuTitle = NSLocalizedString(
        "mediaLibrary.filter.title",
        value: "Filter",
        comment:
            "Title of the toolbar menu that filters the Media Library by media type. Shown when the toolbar moves into its overflow menu and read by VoiceOver."
    )

    static let filterAll = NSLocalizedString(
        "mediaLibrary.filter.all",
        value: "All",
        comment: "Title of the no-filter option in the Media Library filter menu"
    )

    static let filterImages = NSLocalizedString(
        "mediaLibrary.filter.images",
        value: "Images",
        comment: "Title of the images filter option in the Media Library filter menu"
    )

    static let filterVideos = NSLocalizedString(
        "mediaLibrary.filter.videos",
        value: "Videos",
        comment: "Title of the videos filter option in the Media Library filter menu"
    )

    static let filterDocuments = NSLocalizedString(
        "mediaLibrary.filter.documents",
        value: "Documents",
        comment: "Title of the documents filter option in the Media Library filter menu"
    )

    static let filterAudio = NSLocalizedString(
        "mediaLibrary.filter.audio",
        value: "Audio",
        comment: "Title of the audio filter option in the Media Library filter menu"
    )

    static let aspectRatioGrid = NSLocalizedString(
        "mediaLibrary.gridMode.aspectRatio",
        value: "Aspect Ratio Grid",
        comment: "Menu option to switch the grid into aspect-ratio mode"
    )

    static let squareGrid = NSLocalizedString(
        "mediaLibrary.gridMode.square",
        value: "Square Grid",
        comment: "Menu option to switch the grid into square (default) mode"
    )

    static let emptyFiltered = NSLocalizedString(
        "mediaLibrary.empty.filtered",
        value: "No media for this filter",
        comment: "Message shown when the Media Library has items but none match the active filter"
    )

    // MARK: - Accessibility labels (V1 parity)

    static let accessibilityLabelImage = NSLocalizedString(
        "mediaLibrary.accessibility.image",
        value: "Image, %1$@",
        comment: "Accessibility label for an image cell. %1$@ is the creation date."
    )

    static let accessibilityLabelVideo = NSLocalizedString(
        "mediaLibrary.accessibility.video",
        value: "Video, %1$@",
        comment: "Accessibility label for a video cell. %1$@ is the creation date."
    )

    static let accessibilityLabelAudio = NSLocalizedString(
        "mediaLibrary.accessibility.audio",
        value: "Audio, %1$@",
        comment: "Accessibility label for an audio cell. %1$@ is the creation date."
    )

    static let accessibilityLabelDocument = NSLocalizedString(
        "mediaLibrary.accessibility.document",
        value: "Document, %1$@",
        comment:
            "Accessibility label for a document cell. %1$@ is the filename, or the creation date if filename can't be derived."
    )

    static let accessibilityLoadingMedia = NSLocalizedString(
        "mediaLibrary.accessibility.loading",
        value: "Loading media",
        comment: "Accessibility label for a cell that is still loading its data"
    )

    static let accessibilityErrorMedia = NSLocalizedString(
        "mediaLibrary.accessibility.error",
        value: "Media failed to load",
        comment: "Accessibility label for a cell whose underlying media couldn't be loaded"
    )

    // MARK: - Upload error messages

    static let uploadErrorSecurityScopedAccess = NSLocalizedString(
        "mediaLibrary.upload.error.securityScopedAccess",
        value: "Couldn't access the selected file.",
        comment: "Error shown when iOS denies access to a file picked via Files."
    )
    static let uploadErrorFileNotFound = NSLocalizedString(
        "mediaLibrary.upload.error.fileNotFound",
        value: "The selected file could not be found.",
        comment: "Error shown when a picked file no longer exists on disk."
    )
    static let uploadErrorSiteUnavailable = NSLocalizedString(
        "mediaLibrary.upload.error.siteUnavailable",
        value: "Couldn't connect to your site. Check that you're still signed in to it.",
        comment:
            "Error shown on a failed upload when the app has no working connection to the site, for example after the site was removed or its credentials are missing."
    )
    static let uploadErrorDurationCap = NSLocalizedString(
        "mediaLibrary.upload.error.durationCap",
        value: "This video is longer than your site allows.",
        comment: "Error shown when a picked video exceeds the duration cap configured for the blog."
    )
    static let uploadErrorDisallowedType = NSLocalizedString(
        "mediaLibrary.upload.error.disallowedType",
        value: "This file type isn't allowed for upload on your site.",
        comment: "Error shown when a picked file's type is not in the blog's allowed list."
    )
    static let uploadErrorInvalidImage = NSLocalizedString(
        "mediaLibrary.upload.error.invalidImage",
        value: "The selected file isn't a valid image.",
        comment: "Error shown when picked or downloaded bytes do not decode as an image."
    )
    static let uploadErrorImageEncode = NSLocalizedString(
        "mediaLibrary.upload.error.imageEncode",
        value: "Couldn't convert the photo for upload.",
        comment: "Error shown when re-encoding an image (e.g. HEIC to JPEG) fails before upload."
    )
    static let uploadErrorLocationStripFailed = NSLocalizedString(
        "mediaLibrary.upload.error.locationStrip",
        value: "Couldn't remove the location from the photo for upload.",
        comment:
            "Error shown when stripping GPS/location metadata from an image fails and the Remove Location setting is on."
    )
    static let uploadErrorVideoExport = NSLocalizedString(
        "mediaLibrary.upload.error.videoExport",
        value: "Couldn't prepare the video for upload: %1$@",
        comment:
            "Error shown when AVAssetExportSession fails before upload. %1$@ is the underlying error description."
    )
    static let uploadErrorVideoExportNoExporter = NSLocalizedString(
        "mediaLibrary.upload.error.videoExport.noExporter",
        value: "No exporter is available for the selected video quality.",
        comment:
            "Error shown when no AVAssetExportSession can be created for the configured export preset."
    )
    static let uploadErrorUnknownContentType = NSLocalizedString(
        "mediaLibrary.upload.error.unknownContentType",
        value: "Couldn't determine the file type.",
        comment: "Error shown when no UTType can be derived from the picker output."
    )
    static let materializerErrorRemoteDownloadFailed = NSLocalizedString(
        "mediaLibrary.materializer.remoteDownloadFailed",
        value: "Couldn't download the selected media: %1$@",
        comment:
            "Failed-row label when a remote media download (e.g. Stock Photos) failed before upload. %1$@ is the underlying error description."
    )

    // MARK: - Upload fallback display names

    static let uploadFallbackPhotoName = NSLocalizedString(
        "mediaLibrary.upload.fallback.photo",
        value: "Photo",
        comment: "Display name used when a picked photo has no source filename."
    )
    static let uploadFallbackCameraImageName = NSLocalizedString(
        "mediaLibrary.upload.fallback.cameraImage",
        value: "Camera photo",
        comment: "Display name used for camera-captured photos in the Uploads queue."
    )
    static let uploadFallbackCameraVideoName = NSLocalizedString(
        "mediaLibrary.upload.fallback.cameraVideo",
        value: "Camera video",
        comment: "Display name used for camera-captured videos in the Uploads queue."
    )
    static let defaultExternalMediaStem = NSLocalizedString(
        "mediaLibrary.externalMedia.defaultStem",
        value: "External Media",
        comment:
            "Fallback filename stem for external media when the picker provides no usable name"
    )

    // MARK: - Upload banner and uploads screen

    static let uploadBannerUploadingOnlySingle = NSLocalizedString(
        "mediaLibrary.upload.banner.uploadingOnly.single",
        value: "Uploading %1$d item",
        comment: "Banner shown above the grid while a single upload is in flight. %1$d is the count (1)."
    )
    static let uploadBannerUploadingOnly = NSLocalizedString(
        "mediaLibrary.upload.banner.uploadingOnly",
        value: "Uploading %1$d items",
        comment: "Banner shown above the grid while uploads are in flight. %1$d is the count."
    )
    static let uploadBannerMixed = NSLocalizedString(
        "mediaLibrary.upload.banner.mixed",
        value: "Uploading %1$d · %2$d failed",
        comment: "Banner shown when both pending and failed uploads exist. %1$d pending, %2$d failed."
    )
    static let uploadBannerFailedOnlySingle = NSLocalizedString(
        "mediaLibrary.upload.banner.failedOnly.single",
        value: "%1$d upload failed",
        comment: "Banner shown when a single failed upload remains. %1$d is the count (1)."
    )
    static let uploadBannerFailedOnly = NSLocalizedString(
        "mediaLibrary.upload.banner.failedOnly",
        value: "%1$d uploads failed",
        comment: "Banner shown when only failed uploads remain. %1$d is the count."
    )
    static let uploadsScreenTitle = NSLocalizedString(
        "mediaLibrary.uploads.title",
        value: "Uploads",
        comment: "Navigation title for the Uploads queue screen."
    )
    static let uploadsScreenEmpty = NSLocalizedString(
        "mediaLibrary.uploads.empty",
        value: "No Uploads",
        comment: "Empty-state label shown on the Uploads screen when the queue has no items."
    )
    static let uploadsScreenAllUploaded = NSLocalizedString(
        "mediaLibrary.uploads.allUploaded",
        value: "All uploaded",
        comment:
            "Label shown on the Uploads screen when the last upload in the queue finished while the screen was open."
    )
    static let uploadsScreenClose = NSLocalizedString(
        "mediaLibrary.uploads.close",
        value: "Close",
        comment: "Button to dismiss the modally-presented Uploads queue screen."
    )
    static let uploadBulkCancelAllConfirm = NSLocalizedString(
        "mediaLibrary.uploads.bulk.cancelAll.confirm",
        value: "Cancel uploads",
        comment: "Destructive button title in the confirmation alert for canceling every in-flight upload."
    )
    static let uploadBulkCancelAllMessage = NSLocalizedString(
        "mediaLibrary.uploads.bulk.cancelAll.message",
        value: "All in-progress uploads will be cancelled. This can't be undone.",
        comment: "Body of the confirmation alert shown before canceling every in-flight upload."
    )
    static let keepUploading = NSLocalizedString(
        "mediaLibrary.uploads.alert.keepUploading",
        value: "Keep uploading",
        comment: "Cancel-the-alert button on the bulk-cancel confirmation dialog. Keeps uploads running."
    )
    static let uploadActionCancel = NSLocalizedString(
        "mediaLibrary.uploads.cancel",
        value: "Cancel upload",
        comment: "Per-row action: cancel an in-progress upload. Read by VoiceOver."
    )
    static let uploadActionRetry = NSLocalizedString(
        "mediaLibrary.uploads.retry",
        value: "Retry",
        comment: "Per-row action: retry a failed upload."
    )
    static let uploadActionRemove = NSLocalizedString(
        "mediaLibrary.uploads.remove",
        value: "Remove",
        comment: "Per-row action: remove a failed upload from the queue."
    )
    static let uploadBulkRetryAll = NSLocalizedString(
        "mediaLibrary.uploads.bulk.retryAll",
        value: "Retry all failed",
        comment: "Bulk action: retry every failed upload."
    )
    static let uploadBulkRemoveAll = NSLocalizedString(
        "mediaLibrary.uploads.bulk.removeAll",
        value: "Remove all failed",
        comment: "Bulk action: remove every failed upload from the queue."
    )
    static let uploadBulkCancelAll = NSLocalizedString(
        "mediaLibrary.uploads.bulk.cancelAllUploads",
        value: "Cancel all uploads",
        comment: "Bulk action: cancel every in-flight upload."
    )

    // MARK: - Add menu

    static let addMenuTitle = NSLocalizedString(
        "mediaLibrary.addMenu.title",
        value: "Add",
        comment:
            "Title of the toolbar + button that opens the Add menu. Read by VoiceOver and shown when the toolbar moves into its overflow menu."
    )
    static let addMenuPhotoLibrary = NSLocalizedString(
        "mediaLibrary.addMenu.photoLibrary",
        value: "Photo Library",
        comment: "Add-menu item that opens the system photo library picker."
    )
    static let addMenuTakePhoto = NSLocalizedString(
        "mediaLibrary.addMenu.takePhoto",
        value: "Take Photo",
        comment: "Add-menu item that opens the camera in photo mode."
    )
    static let addMenuTakeVideo = NSLocalizedString(
        "mediaLibrary.addMenu.takeVideo",
        value: "Take Video",
        comment: "Add-menu item that opens the camera in video mode."
    )
    static let addMenuChooseFile = NSLocalizedString(
        "mediaLibrary.addMenu.chooseFile",
        value: "Choose File",
        comment: "Add-menu item that opens the system file picker."
    )

    // MARK: - Detail — fields

    static let detailFieldTitle = NSLocalizedString(
        "mediaLibrary.detail.field.title.label",
        value: "Title",
        comment: "Label for the title field on the media detail screen"
    )
    static let detailFieldCaption = NSLocalizedString(
        "mediaLibrary.detail.field.caption.label",
        value: "Caption",
        comment: "Label for the caption field on the media detail screen"
    )
    static let detailFieldDescription = NSLocalizedString(
        "mediaLibrary.detail.field.description.label",
        value: "Description",
        comment: "Label for the description field on the media detail screen"
    )
    static let detailFieldAltText = NSLocalizedString(
        "mediaLibrary.detail.field.altText.label",
        value: "Alt Text",
        comment: "Label for the alt text field on the media detail screen"
    )

    static let detailFieldTitlePlaceholder = NSLocalizedString(
        "mediaLibrary.detail.field.title.placeholder",
        value: "Title",
        comment: "Placeholder for the title editor"
    )
    static let detailFieldCaptionPlaceholder = NSLocalizedString(
        "mediaLibrary.detail.field.caption.placeholder",
        value: "Caption",
        comment: "Placeholder for the caption editor"
    )
    static let detailFieldDescriptionPlaceholder = NSLocalizedString(
        "mediaLibrary.detail.field.description.placeholder",
        value: "Description",
        comment: "Placeholder for the description editor"
    )
    static let detailFieldAltTextPlaceholder = NSLocalizedString(
        "mediaLibrary.detail.field.altText.placeholder",
        value: "Alt text",
        comment: "Placeholder for the alt text editor"
    )

    static let detailFieldTitleHint = NSLocalizedString(
        "mediaLibrary.detail.field.title.hint",
        value: "Image title",
        comment: "Hint shown under the title editor"
    )
    static let detailFieldCaptionHint = NSLocalizedString(
        "mediaLibrary.detail.field.caption.hint",
        value: "Image caption",
        comment: "Hint shown under the caption editor"
    )
    static let detailFieldDescriptionHint = NSLocalizedString(
        "mediaLibrary.detail.field.description.hint",
        value: "Image description",
        comment: "Hint shown under the description editor"
    )
    static let detailFieldAltTextHint = NSLocalizedString(
        "mediaLibrary.detail.field.altText.hint",
        value: "Alt text",
        comment: "Hint shown under the alt text editor"
    )

    static let detailShareErrorInvalidURL = NSLocalizedString(
        "mediaLibrary.detail.share.error.invalidURL",
        value: "Source URL is invalid.",
        comment: "Error shown when share fails due to an invalid source URL."
    )
    static let detailShareCancelAccessibility = NSLocalizedString(
        "mediaLibrary.detail.share.cancelAccessibility",
        value: "Cancel share",
        comment: "Accessibility label for the in-progress share spinner; tapping it cancels the share download."
    )

    static let detailPreviewImageAccessibility = NSLocalizedString(
        "mediaLibrary.detail.preview.imageAccessibility",
        value: "Image preview",
        comment: "Accessibility label for the image preview header."
    )
    static let detailPreviewVideoAccessibility = NSLocalizedString(
        "mediaLibrary.detail.preview.videoAccessibility",
        value: "Video preview",
        comment: "Accessibility label for the video preview header."
    )
    static let detailPreviewAudioAccessibility = NSLocalizedString(
        "mediaLibrary.detail.preview.audioAccessibility",
        value: "Audio",
        comment: "Accessibility label for the audio icon header."
    )
    static let detailPreviewDocumentAccessibility = NSLocalizedString(
        "mediaLibrary.detail.preview.documentAccessibility",
        value: "Document",
        comment: "Accessibility label for the document icon header."
    )

    static let commonDone = NSLocalizedString(
        "mediaLibrary.common.done",
        value: "Done",
        comment: "Confirmation action — used in editor toolbars"
    )
    static let commonOK = NSLocalizedString(
        "mediaLibrary.common.ok",
        value: "OK",
        comment: "Acknowledgement action — used in alert dismissals"
    )
    static let commonCancel = NSLocalizedString(
        "mediaLibrary.common.cancel",
        value: "Cancel",
        comment: "Cancel action — used in alert dismissals"
    )
    static let commonShare = NSLocalizedString(
        "mediaLibrary.common.share",
        value: "Share",
        comment: "Accessibility label for the share button"
    )

    static let detailMetadataURL = NSLocalizedString(
        "mediaLibrary.detail.metadata.url",
        value: "URL",
        comment: "Label for the URL row on the media detail screen"
    )
    static let detailMetadataFileName = NSLocalizedString(
        "mediaLibrary.detail.metadata.fileName",
        value: "File Name",
        comment: "Label for the file name row on the media detail screen"
    )
    static let detailMetadataFileType = NSLocalizedString(
        "mediaLibrary.detail.metadata.fileType",
        value: "File Type",
        comment: "Label for the file type row on the media detail screen"
    )
    static let detailMetadataFileSize = NSLocalizedString(
        "mediaLibrary.detail.metadata.fileSize",
        value: "File Size",
        comment: "Label for the file size row on the media detail screen"
    )
    static let detailMetadataDimensions = NSLocalizedString(
        "mediaLibrary.detail.metadata.dimensions",
        value: "Dimensions",
        comment: "Label for the dimensions row on the media detail screen"
    )
    static let detailMetadataUploaded = NSLocalizedString(
        "mediaLibrary.detail.metadata.uploaded",
        value: "Uploaded",
        comment: "Label for the uploaded-date row on the media detail screen"
    )
    static let detailMetadataMimeType = NSLocalizedString(
        "mediaLibrary.detail.metadata.mimeType",
        value: "MIME Type",
        comment: "Label for the MIME type row on the media detail screen"
    )
    static let detailIdFooter = NSLocalizedString(
        "mediaLibrary.detail.idFooter",
        value: "ID %1$@",
        comment: "Footer caption showing the entity ID; %1$@ is the media ID, e.g. 1305"
    )
    static let detailUnableToSaveTitle = NSLocalizedString(
        "mediaLibrary.detail.unableToSaveTitle",
        value: "Unable to save changes",
        comment: "Title for the notice shown when saving a media item's title, caption, description or alt text fails"
    )
    static let detailUnableToEditTitle = NSLocalizedString(
        "mediaLibrary.detail.unableToEditTitle",
        value: "Unable to edit",
        comment: "Title for the alert shown on the media detail screen when fetching an item's editable text fails after tapping a field"
    )
    static let detailUnableToDeleteTitle = NSLocalizedString(
        "mediaLibrary.detail.unableToDeleteTitle",
        value: "Unable to delete media",
        comment: "Title for the delete-failure alert on the detail screen"
    )
    static let detailUnableToShareTitle = NSLocalizedString(
        "mediaLibrary.detail.unableToShareTitle",
        value: "Unable to share media",
        comment: "Title for the share-failure alert on the detail screen"
    )
    static let detailDeleteConfirmation = NSLocalizedString(
        "mediaLibrary.detail.deleteConfirmation",
        value: "Are you sure you want to permanently delete this item?",
        comment: "Confirmation message in the delete alert"
    )
    static let detailDeleteAction = NSLocalizedString(
        "mediaLibrary.detail.deleteAction",
        value: "Delete",
        comment: "Destructive button title in the delete-confirmation alert"
    )

    // MARK: - Selection mode

    static let selectionSelect = NSLocalizedString(
        "mediaLibrary.selection.select",
        value: "Select",
        comment: "Nav-bar button that enters selection mode in the V2 Media Library."
    )

    static let selectionTitleEmpty = NSLocalizedString(
        "mediaLibrary.selection.title.empty",
        value: "Select Items",
        comment: "Bottom toolbar title shown in selection mode when no items are selected."
    )

    static let selectionTitleImageSingular = NSLocalizedString(
        "mediaLibrary.selection.title.image.singular",
        value: "%1$d Image Selected",
        comment: "Bottom toolbar title when exactly one image is selected. %1$d is the count (always 1 here)."
    )

    static let selectionTitleImagePlural = NSLocalizedString(
        "mediaLibrary.selection.title.image.plural",
        value: "%1$d Images Selected",
        comment: "Bottom toolbar title when 2+ images are selected. %1$d is the count."
    )

    static let selectionTitleItemSingular = NSLocalizedString(
        "mediaLibrary.selection.title.item.singular",
        value: "%1$d Item Selected",
        comment: "Bottom toolbar title when exactly one item is selected (mixed or non-image)."
    )

    static let selectionTitleItemPlural = NSLocalizedString(
        "mediaLibrary.selection.title.item.plural",
        value: "%1$d Items Selected",
        comment: "Bottom toolbar title when 2+ items are selected (mixed or non-image)."
    )

    // The single-item delete-confirmation title and the destructive "Delete"
    // action label are shared with the detail screen (`detailDeleteConfirmation`
    // / `detailDeleteAction`); only the multi-item confirmation is selection-only.
    static let selectionDeleteConfirmationMany = NSLocalizedString(
        "mediaLibrary.selection.deleteConfirmation.many",
        value: "Are you sure you want to permanently delete these items?",
        comment: "Confirmation dialog title when deleting multiple items from the V2 Media Library."
    )

    static let selectionDeleteFailedMessage = NSLocalizedString(
        "mediaLibrary.selection.deleteFailed.message",
        value: "Some items couldn't be deleted. Please try again.",
        comment: "Alert message shown when a bulk delete fails for some or all of the selected items."
    )

    static let selectionShareNothingMessage = NSLocalizedString(
        "mediaLibrary.selection.shareNothing.message",
        value: "The selected items can't be shared.",
        comment: "Alert message shown when none of the selected items has a shareable media URL."
    )

    static let selectionDeleteAccessibilityLabel = NSLocalizedString(
        "mediaLibrary.selection.delete.accessibilityLabel",
        value: "Delete selected items",
        comment: "VoiceOver label for the icon-only Trash button in the selection-mode bottom toolbar."
    )

    static let accessibilitySelected = NSLocalizedString(
        "mediaLibrary.selection.accessibility.selected",
        value: "Selected",
        comment: "VoiceOver value for a cell whose checkmark badge is on in selection mode."
    )

    static let accessibilityNotSelected = NSLocalizedString(
        "mediaLibrary.selection.accessibility.notSelected",
        value: "Not selected",
        comment: "VoiceOver value for a cell whose checkmark badge is off in selection mode."
    )

    static let shareAccessibilityPreparing = NSLocalizedString(
        "mediaLibrary.selection.share.accessibility.preparing",
        value: "Preparing items to share",
        comment: "VoiceOver label for the inline progress indicator while a bulk share is downloading."
    )

    static let cellDeletingAccessibilityValue = NSLocalizedString(
        "mediaLibrary.selection.cell.accessibility.deleting",
        value: "Deleting",
        comment: "VoiceOver value appended to a cell that has an in-flight delete request."
    )
}

import FoldrCore

extension PlaceIcon {
    var title: String {
        switch self {
        case .folder: return "Folder"
        case .home: return "Home"
        case .documents: return "Documents"
        case .photos: return "Photos"
        case .camera: return "Camera"
        case .music: return "Music"
        case .video: return "Video"
        case .work: return "Work"
        case .archive: return "Archive"
        case .code: return "Code"
        case .downloads: return "Downloads"
        case .desktop: return "Desktop"
        case .drive: return "Drive"
        case .network: return "Network"
        case .favorite: return "Favorite"
        case .art: return "Art"
        }
    }

    var pixelIcon: PixelIcon {
        switch self {
        case .folder: return .folder
        case .home: return .home
        case .documents: return .file
        case .photos: return .image
        case .camera: return .photos
        case .music: return .music
        case .video: return .video
        case .work: return .briefcase
        case .archive: return .archive
        case .code: return .terminal
        case .downloads: return .download
        case .desktop: return .desktop
        case .drive: return .disk
        case .network: return .network
        case .favorite: return .star
        case .art: return .palette
        }
    }
}

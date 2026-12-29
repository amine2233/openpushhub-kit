# ``PushNotificationServiceExtensionKit``

A Notification Service Extension that attaches the image of OpenPushHub's `image-url` key.

## Overview

```swift
import PushNotificationServiceExtensionKit

final class NotificationService: PushNotificationServiceExtension {}
```

OpenPushHub sets `mutable-content` whenever a push has an image, so iOS runs the extension. The image is
downloaded over `https` (10 MB max) into a file named after its type, then attached. When the time runs
out, the original content is shown.

## Topics

- ``PushNotificationServiceExtension``
- ``NotificationAttachmentDownloader``

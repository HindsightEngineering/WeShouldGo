# App icon

Regenerate the icon PNGs into the asset catalog:

```sh
swiftc -O Tools/AppIcon/render.swift -o /tmp/render-icon && /tmp/render-icon WeShouldGo/Assets.xcassets/AppIcon.appiconset
```

The asset catalog gives iOS light, dark (transparent background) and tinted (grayscale) variants plus macOS sizes; the system applies the Liquid Glass treatment. To move to a layered Icon Composer `.icon`, export the layers from this drawing (sky, clouds, plane and trail, suitcase) and import them into Icon Composer.

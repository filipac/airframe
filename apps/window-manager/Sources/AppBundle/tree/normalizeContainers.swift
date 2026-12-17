extension Workspace {
    @MainActor func normalizeContainers() {
        if centerFocusTarget != nil && centerFocusedWindow == nil { centerFocusTarget = nil }
        let root = rootTilingContainer
        // Check before flattening so the last surviving group cannot become a new zoom scope.
        // A still-live split inside a single-child wrapper can be promoted to the root here.
        let zoom = zoomedGroupScope
        root.unbindEmptyAndFlattenContainersRecursive()
        if let zoom {
            zoomedGroupContainer = groupScope?.container
            // Flattening and newly detected windows can raise children that never had focus.
            if let focused = zoom.focusedWindow, root.mostRecentLiveTilingWindow !== focused {
                focused.markAsMostRecentChild()
            }
        } else if zoomedGroupContainer != nil {
            zoomedGroupContainer = nil
        }
        // rootTilingContainer.deriveAxLifeStatusRecursive()
        if config.enableNormalizationOppositeOrientationForNestedContainers {
            root.normalizeOppositeOrientationForNestedContainersRecursive(parentOrientation: nil)
        }
    }
}

extension TilingContainer {
    /// This function has probably way too many responsibilities:
    /// 1. It unbinds empty containers
    /// 2. It flattens containers that contain only a single child (excluding the root container)
    /// 3. It sets correct lifeStatus values
    ///
    /// todo: It's not clear what happens with mru in this function (does mru get rewritten by the recursive calls?).
    ///       Is it O(n^2) complexity?
    @MainActor fileprivate func unbindEmptyAndFlattenContainersRecursive() {
        // A lone survivor must not turn a future, unrelated window into a tab.
        if isTabbed && children.count < 2 { isTabbed = false }
        if isRootContainer { // Special logic for root node to keep it always bound
            if let child = children.singleOrNil() as? TilingContainer, config.enableNormalizationFlattenContainers {
                let tab = child.isTabbed ? child.mostRecentLiveTilingWindow : nil
                child.unbindFromParent()
                for grandChild in child.children {
                    let data = grandChild.unbindFromParent()
                    grandChild.bind(to: self, adaptiveWeight: data.adaptiveWeight, index: INDEX_BIND_LAST)
                }
                self.copyFrom(child)
                tab?.markAsMostRecentChild()
            }
            for child in children {
                (child as? TilingContainer)?.unbindEmptyAndFlattenContainersRecursive()
            }
            self.lifeStatus = .alive
        } else if let child = children.singleOrNil(), config.enableNormalizationFlattenContainers {
            child.unbindFromParent()
            let mru = parent?.mostRecentChild
            let previousBinding = unbindFromParent() // Kill the current node
            child.bind(to: previousBinding.parent, adaptiveWeight: previousBinding.adaptiveWeight, index: previousBinding.index)
            (child as? TilingContainer)?.unbindEmptyAndFlattenContainersRecursive()
            if mru != self {
                mru?.markAsMostRecentChild()
            } else {
                child.markAsMostRecentChild()
            }
        } else {
            var inhabitedChildrenCount = 0
            for child in children {
                (child as? TilingContainer)?.unbindEmptyAndFlattenContainersRecursive()
                inhabitedChildrenCount += child.tilingTreeNodeCasesOrDie().isInhabited ? 1 : 0
            }
            if children.isEmpty {
                unbindFromParent()
            }
            if inhabitedChildrenCount == 1 && config.enableNormalizationFlattenContainers {
                lifeStatus = .mustBeFlattened
            } else {
                lifeStatus = inhabitedChildrenCount > 0 ? .alive : .deadOrInvisible
            }
        }
    }
}

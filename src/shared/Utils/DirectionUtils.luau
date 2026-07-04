local DirectionUtils = {}

function DirectionUtils.GetHorizontalDirection(pos1: Vector3, pos2: Vector3): number
    local horizontalPos1 = Vector3.new(pos1.X, 0, pos1.Z)
    local horizontalPos2 = Vector3.new(pos2.X, 0, pos2.Z)
    return (horizontalPos2 - horizontalPos1).Unit
end

return DirectionUtils
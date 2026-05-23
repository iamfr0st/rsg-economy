RSGEcon = RSGEcon or {}

function RSGEcon.NormalizeName(value)
    local text = tostring(value or ''):lower()
    text = text:gsub('[%s%-]+', '_')
    text = text:gsub('[^%w_]', '')
    text = text:gsub('^_+', ''):gsub('_+$', '')
    return text
end

function RSGEcon.NormalizeCategory(value)
    return RSGEcon.NormalizeName(value ~= nil and value or 'sales')
end

function RSGEcon.Round2(value)
    local num = tonumber(value or 0) or 0
    return math.floor((num + 0.0000001) * 100 + 0.5) / 100
end

function RSGEcon.ToCents(value)
    local num = tonumber(value or 0) or 0
    return math.floor((num * 100) + 0.5)
end

function RSGEcon.FromCents(value)
    return (tonumber(value or 0) or 0) / 100.0
end

function RSGEcon.NormalizeCoords(coords)
    if type(coords) ~= 'table' then
        return nil
    end

    if coords.x ~= nil and coords.y ~= nil then
        return {
            x = tonumber(coords.x) or 0.0,
            y = tonumber(coords.y) or 0.0,
            z = tonumber(coords.z) or 0.0,
        }
    end

    if type(coords[1]) == 'number' and type(coords[2]) == 'number' then
        return {
            x = tonumber(coords[1]) or 0.0,
            y = tonumber(coords[2]) or 0.0,
            z = tonumber(coords[3]) or 0.0,
        }
    end

    return nil
end

RSGEcon.DefaultCategories = {
    sales = true,
    trade = true,
    property = true,
    service = true,
    stable_sales = true,
    item_purchase = true,
}

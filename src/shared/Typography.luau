--!strict
-- The text roles (Config/Ui faces, roles, textScale): what font, size, outline and inner space a text of a role and a
-- step gets on a device, and how far to move it down so its letters sit in the middle of its box. Pure: the config is
-- passed in; Theme.type (client) and the server's signs apply the result.

local Typography = {}

export type Step = "s" | "m" | "l" | "xl"
export type Face = {
	family: string,
	weight: string,
	enum: string,
	lift: number,
	capHeight: number,
	tabular: boolean,
	caps: boolean?, -- drawn in capitals: the client upper-cases its words (Theme.type)
}
export type Role = {
	face: string,
	steps: { [string]: number },
	min: number,
	stroke: number,
	padX: number,
	align: string?,
}
export type Config = {
	faces: { [string]: Face },
	roles: { [string]: Role },
	textScale: { [string]: number },
}
export type Resolved = {
	role: string,
	face: Face,
	size: number, -- the largest size, in design pixels, already scaled for the device
	min: number, -- the smallest a scaled text may shrink to
	stroke: number,
	padX: number,
	align: string,
}

Typography.STEPS = { "s", "m", "l", "xl" }

-- The role `name` at `step` on `device` ("pc", "tablet", "phone", "console"; unknown devices count as a PC). Errors on
-- an unknown role or step, so a typo shows at once.
function Typography.resolve(config: Config, name: string, step: string, device: string): Resolved
	local role = config.roles[name]
	assert(role, `Typography: no role {name}`)
	local base = role.steps[step]
	assert(base, `Typography: role {name} has no step {step}`)
	local face = config.faces[role.face]
	assert(face, `Typography: role {name} names no face {role.face}`)
	local scale = config.textScale[device] or 1
	local size = math.floor(base * scale + 0.5)
	return {
		role = name,
		face = face,
		size = size,
		min = math.min(role.min, size),
		stroke = role.stroke,
		padX = role.padX,
		align = role.align or "Center",
	}
end

-- How many pixels to move a text of `face` drawn at `size` down, so its capitals and digits sit in the middle of its
-- line (whole pixels: half pixels blur the letters).
function Typography.lift(face: Face, size: number): number
	return math.floor(face.lift * size + 0.5 + 1e-9) -- 0.145 * 100 is 14.4999... in floats
end

-- The face of a role (for texts built where Theme does not reach: the server's signs in the world, which are scaled
-- into their box and move down by `face.lift` of their box, as a scaled text is about as big as its box).
function Typography.face(config: Config, name: string): Face
	return Typography.resolve(config, name, "m", "pc").face
end

-- The size whose capitals are `capPixels` tall in `face` (to match words of two faces by eye).
function Typography.sizeForCaps(face: Face, capPixels: number): number
	return capPixels / face.capHeight
end

return Typography

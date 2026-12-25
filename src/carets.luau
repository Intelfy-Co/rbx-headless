-- The text cursor of a focused TextBox: where it is, what is selected, and how far the
-- text moves to show it, as measured in Studio on 2026-12-25.
return function(host, env)
	-- The cursor shows and hides by turns, starting over with the focus and with what is
	-- typed, but not when a script moves it.
	local BLINK = 0.3
	-- How far across a character a place counts as the one after it.
	local PAST = 0.7
	local states = host.byObject()
	local ACROSS = { Left = 0, Center = 0.5, Right = 1 }
	local DOWN = { Top = 0, Center = 0.5, Bottom = 1 }

	local function rowsOf(o, text)
		return host.textRowsOf(host.textDrawn(o, text))
	end
	-- The row a cursor is on, and how far along it.
	local function find(rows, cursor)
		local row, along = rows[1], 0
		for _, r in ipairs(rows) do
			if r.places[1] > cursor then
				break
			end
			row = r
		end
		for i, place in row.places do
			if place <= cursor then
				along = row.reaches[i]
			end
		end
		return row, along
	end
	-- Where each row starts from the left and top of the room, without what it is moved.
	local function lay(o, rows, room)
		local across, down = ACROSS[o.TextXAlignment.Name], DOWN[o.TextYAlignment.Name]
		return function(row)
			return (room.X - row.wide) * across
		end, (room.Y - rows.tall) * down
	end
	-- Text wider than its room moves no more than it must to keep the cursor and its
	-- one pixel in it, and what no longer reaches the far side moves back.
	local function settle(o, state)
		local _, room = host.textPlace(o)
		local rows = rowsOf(o, state.text)
		local left, top = lay(o, rows, room)
		local row, along = find(rows, state.cursor)
		local wide = 0
		for _, r in ipairs(rows) do
			wide = math.max(wide, r.sum)
		end
		local x, y = state.by.X, state.by.Y
		if wide > room.X - 1 then
			x = math.max(x, room.X - 1 - wide)
			local at = left(row) + along
			x = math.max(math.min(x, room.X - 1 - at), -at)
		else
			x = 0
		end
		local at = top + row.top
		if row.high > room.Y then
			y = (room.Y - row.high) / 2 - at
		elseif rows.tall > room.Y then
			y = math.max(y, room.Y - rows.tall)
			y = math.max(math.min(y, room.Y - row.high - at), -at)
		else
			y = 0
		end
		return Vector2.new(x, y)
	end
	-- What changes between two frames that are drawn counts once, by how it ends. Input
	-- comes before a frame is drawn, and the scripts that a frame resumes run after.
	local FRAME = 1 / 60
	local function drawn()
		return env.time() + (if host.arriving then 0 else FRAME)
	end
	local function note(o)
		local state = states[o]
		if state then
			local at = drawn()
			if at > state.at + 1e-4 then
				state.by = settle(o, state)
				state.at = at
			end
			state.text, state.cursor = o.Text, o.CursorPosition
		end
	end
	-- How far the text is moved as it is now.
	local function moved(o)
		local state = states[o]
		if not state then
			return Vector2.zero
		end
		note(o)
		return settle(o, state)
	end
	host.watchChanges(note, { Text = true, CursorPosition = true }, function(class)
		return class == "TextBox"
	end)

	function host.caretStarts(o)
		host.keep(states, o, { since = env.time(), at = drawn(), by = Vector2.zero, text = o.Text, cursor = o.CursorPosition })
	end
	function host.caretTyped(o)
		if states[o] then
			states[o].since = env.time()
		end
	end
	function host.caretEnds(o)
		host.keep(states, o, nil)
	end
	-- What a picture shows of a focused TextBox: how far its text is moved, the cursor's
	-- place when it shows, and the parts of the rows that are selected, from the text's
	-- room; or nil.
	function host.caretOf(o)
		local state = states[o]
		if not state or not host.focusedOn(o) then
			return nil
		end
		local by = moved(o)
		local _, room = host.textPlace(o)
		local hint = o.Text == "" and o.PlaceholderText ~= ""
		local rows = rowsOf(o, if hint then o.PlaceholderText else o.Text)
		local left, top = lay(o, rows, room)
		local out = { by = by, marks = {} }
		local cursor, from = if hint then 1 else o.CursorPosition, o.SelectionStart
		local most = o.MaxVisibleGraphemes
		if o.TextEditable and cursor >= 1 and (most < 0 or cursor < most) and (env.time() - state.since) % (2 * BLINK) < BLINK - 1e-6 then
			local row, along = find(rows, cursor)
			out.at = Vector2.new(left(row) + along, top + row.top) + by
			out.high = row.high
		end
		if cursor >= 1 and from >= 1 and from ~= cursor and not hint then
			local a, b = math.min(from, cursor), math.max(from, cursor)
			out.from, out.to = a, b
			for i, row in ipairs(rows) do
				local first, last = row.places[1], row.places[#row.places]
				if last < a or first >= b then
					continue
				end
				local x0 = select(2, find({ row }, math.max(a, first)))
				local x1 = select(2, find({ row }, math.min(b, last)))
				-- An empty line shows that it is selected by the width of a space.
				if row.wide == 0 and rows[i + 1] then
					x1 = host.textRowsOf(host.textDrawn(o, " "))[1].wide
				end
				if x1 > x0 then
					local at = Vector2.new(left(row) + x0, top + row.top) + by
					table.insert(out.marks, { at = at, size = Vector2.new(x1 - x0, row.high) })
				end
			end
		end
		return out
	end
	local function placeAt(row, x)
		local best = row.places[1]
		for i = 2, row.last do
			local before = row.reaches[i - 1]
			if x < before + (row.reaches[i] - before) * PAST then
				break
			end
			best = row.places[i]
		end
		return best
	end
	-- Where a click puts the cursor of a TextBox.
	function host.caretAt(o, at)
		local text = o.Text
		if text == "" or not utf8.len(text) then
			return #text + 1
		end
		local origin, room = host.textPlace(o)
		local rows = host.rawText(rowsOf, o, text)
		local left, top = lay(o, rows, room)
		origin += moved(o)
		local x, y = at.X - origin.X, at.Y - origin.Y - top
		local row = rows[1]
		for i, r in ipairs(rows) do
			-- The gap above a line is the line's own.
			local above = rows[i - 1]
			if above and y >= above.top + above.high - 1e-3 then
				row = r
			end
		end
		return placeAt(row, x - left(row))
	end
	-- Where Home and End take the cursor: to the ends of its line.
	function host.caretEdge(o, last)
		local row = find(rowsOf(o, o.Text), o.CursorPosition)
		return if last then row.places[row.last] else row.places[1]
	end
	-- Where Up and Down take the cursor: to the place nearest to it on the next line.
	function host.caretBeside(o, by)
		local _, room = host.textPlace(o)
		local rows = rowsOf(o, o.Text)
		local left = lay(o, rows, room)
		local row, along = find(rows, o.CursorPosition)
		local to = rows[table.find(rows, row) + by]
		if not to then
			return o.CursorPosition
		end
		local x = left(row) + along - left(to)
		local best, away = 1, math.huge
		for i, reach in to.reaches do
			if math.abs(reach - x) < away then
				best, away = i, math.abs(reach - x)
			end
		end
		return to.places[best]
	end
end

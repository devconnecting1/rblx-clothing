--!nocheck
-- Entry point run by scripts/preview.mjs with the Luau CLI:
--   luau tools/ui-preview/mock/main.luau
-- For each viewport it boots a fresh mock DataModel, runs the REAL client
-- LocalScript (src/client/init.client.luau), drives a few user interactions
-- through the real button signals, and prints every captured GUI tree as JSON.

local R = require("./runtime")
local F = require("./fixtures")
local Server = require("./server")
local Ser = require("./serialize")
local gen = require("../.gen/sources") -- written by scripts/preview.mjs

-- Recreates the Rojo tree (default.project.json) inside the mock DataModel.
local function buildTree()
	for _, node in gen.nodes do
		local parent = R.game
		for i = 1, #node.path - 1 do
			local name = node.path[i]
			local nextInst = parent:FindFirstChild(name)
			if not nextInst then
				nextInst = R.engineInstance(
					if name == "StarterPlayerScripts" then "StarterPlayerScripts" else "Folder",
					name,
					parent
				)
			end
			parent = nextInst
		end
		local name = node.path[#node.path]
		local inst = parent:FindFirstChild(name)
		if not inst then
			inst = R.engineInstance(node.class, name, parent)
		end
		if node.source then
			R.attachSource(inst, node.source, node.file)
		end
	end
end

local function must(inst, what)
	if not inst then
		error(
			"preview scenario could not find "
				.. what
				.. " (did the UI structure change? update tools/ui-preview/mock/main.luau)",
			2
		)
	end
	return inst
end

local function findButtonByText(root, prefix)
	for _, d in root:GetDescendants() do
		if d:IsA("TextButton") and string.sub(d.Text, 1, #prefix) == prefix then
			return d
		end
	end
	return nil
end

local output = { viewports = Ser.arr({}), scenes = Ser.arr({}), errors = Ser.arr({}), logs = Ser.arr({}) }

for _, vp in gen.viewports do
	R.reset()
	buildTree()
	R.setViewport(vp.w, vp.h, vp.insets)
	local world = Server.install(R, F)
	table.insert(output.viewports, vp)

	-- StarterPlayerScripts are copied into Player.PlayerScripts and run there.
	local starter = R.services.StarterPlayer:FindFirstChild("StarterPlayerScripts")
	for _, s in (if starter then starter:GetChildren() else {}) do
		if s:IsA("LocalScript") then
			local copy = s:Clone()
			copy.Parent = world.player.PlayerScripts
			R.runScript(copy)
		end
	end
	R.advance(0.1)

	local playerGui = world.player.PlayerGui
	local function capture(state: string, title: string)
		R.advance(0) -- flush deferred work
		local guis = Ser.arr({})
		for _, g in playerGui:GetChildren() do
			if g:IsA("ScreenGui") then
				table.insert(guis, Ser.instance(R, g))
			end
		end
		table.insert(output.scenes, {
			id = vp.name .. "--" .. state,
			viewport = vp.name,
			state = state,
			title = title,
			guis = guis,
		})
	end

	local ok, err = pcall(function()
		local gui = must(playerGui:FindFirstChild("CatalogUI"), "PlayerGui.CatalogUI")
		local grid = must(gui:FindFirstChild("Grid", true), "the catalog Grid")

		-- 1) Catalog (Featured), with "show off-sale" enabled so every sale state appears.
		R.click(must(findButtonByText(gui, "Mostrar fora de venda"), "the off-sale toggle"))
		R.advance(2)
		capture("catalog", "Catálogo — Featured (inclui fora de venda)")

		-- 2) Try items on through the real card buttons.
		for _, key in F.tryOn do
			local card = must(grid:FindFirstChild(key), "card " .. key)
			R.click(must(card:FindFirstChild("Try"), "Try button of " .. key))
			R.advance(0.3)
		end
		R.advance(1.2)
		capture("try-on", "Provando 2 itens")

		-- 3) Favorites tab (toasts expire first).
		R.advance(5)
		local tabs = must(gui:FindFirstChild("Tabs", true), "the category tabs")
		R.click(must(tabs:FindFirstChild("Favorites"), "the Favorites tab"))
		R.advance(1)
		capture("favorites", "Aba Favoritos")

		-- 4) Catalog closed with the header's close button (the floating
		--    "Catálogo" button then appears to reopen it).
		R.click(must(gui:FindFirstChild("CloseCatalog", true), "the close button"))
		R.advance(0.5)
		capture("closed", "Catálogo fechado")
	end)
	if not ok then
		R.recordError("[scenario " .. vp.name .. "] " .. tostring(err))
	end

	for _, e in R.errors do
		table.insert(output.errors, "[" .. vp.name .. "] " .. e)
	end
	for _, l in R.logs do
		if l.level ~= "error" then
			table.insert(output.logs, "[" .. vp.name .. "] " .. l.level .. ": " .. l.msg)
		end
	end
	for k, n in R.absoluteReads do
		table.insert(
			output.logs,
			string.format(
				"[%s] note: UI code read %s %d time(s); the mock returns 0 (layout happens in the renderer)",
				vp.name,
				k,
				n
			)
		)
	end
end

print("@@PREVIEW_JSON@@" .. Ser.json(output))

local ns = vim.api.nvim_create_namespace("test_duration")

local JunitResult = require("neotest-java.model.junit_result")
local result, merge = JunitResult.result, JunitResult.merge_results

local function seconds(r)
	return tonumber(r.testcase._attr.time) or 0
end

JunitResult.result = function(self)
	local out = result(self)
	out.duration = seconds(self)
	return out
end

JunitResult.merge_results = function(results, ...)
	local out = merge(results, ...)
	local runs = { total = #results, passed = 0 }
	out.duration = 0
	for _, r in ipairs(results) do
		local s = seconds(r)
		out.duration = out.duration + s
		if r:status() == "passed" then
			runs.passed = runs.passed + 1
		end
	end
	out.runs = runs
	return out
end

local function format(s)
	if s < 0.001 then
		return "<1ms"
	end
	if s < 1 then
		return ("%dms"):format(math.floor(s * 1000 + 0.5))
	end
	return ("%.2fs"):format(s)
end

local function show(pos, res)
	local buf = vim.fn.bufnr(pos.path)
	if buf == -1 or not vim.api.nvim_buf_is_loaded(buf) then
		return
	end

	local name = pos.name:match("^[%w_$]+")
	local row = pos.range[1]
	local lines = vim.api.nvim_buf_get_lines(buf, row, pos.range[3] + 1, false)
	for i, line in ipairs(lines) do
		if name and line:find(name .. "%s*%(") then
			row = row + i - 1
			break
		end
	end

	vim.api.nvim_buf_clear_namespace(buf, ns, row, row + 1)
	local failed = res.status == "failed"
	local text = (failed and "✗ " or "✓ ") .. format(res.duration)
	local runs = res.runs
	if runs then
		text = ("%s  %d/%d passed"):format(text, runs.passed, runs.total)
	end
	vim.api.nvim_buf_set_extmark(buf, ns, row, 0, {
		virt_text = {
			{ text, failed and "DiagnosticError" or "DiagnosticOk" },
		},
	})
end

return function(client)
	client.listeners.results = function(adapter_id, results)
		vim.schedule(function()
			for id, res in pairs(results) do
				local tree = res.duration and client:get_position(id, { adapter = adapter_id })
				if tree and tree:data().type == "test" then
					show(tree:data(), res)
				end
			end
		end)
	end
	return {}
end

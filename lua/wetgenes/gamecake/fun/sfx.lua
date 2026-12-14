--
-- (C) 2016 Kriss@XIXs.com
--
--local coroutine,package,string,table,math,io,os,debug,assert,dofile,error,_G,getfenv,getmetatable,ipairs,Gload,loadfile,loadstring,next,pairs,pcall,print,rawequal,rawget,rawset,select,setfenv,setmetatable,tonumber,tostring,type,unpack,_VERSION,xpcall,module,require=coroutine,package,string,table,math,io,os,debug,assert,dofile,error,_G,getfenv,getmetatable,ipairs,load,loadfile,loadstring,next,pairs,pcall,print,rawequal,rawget,rawset,select,setfenv,setmetatable,tonumber,tostring,type,unpack,_VERSION,xpcall,module,require

-- A copper like background, uses a glsl fragment program to fill the screen,

local wire=require("wetgenes.wire")

local wzips=require("wetgenes.zips")

local bitsynth=require("wetgenes.gamecake.fun.bitsynth")

--module
local M={ modname=(...) } ; package.loaded[M.modname]=M

function M.bake(oven,sfx)

	local cake=oven.cake
	local sounds=cake.sounds -- the gamecake sound interface


sfx.load=function()
	return sfx
end

sfx.setup=function()

	sfx.load()

	local env={ -- bitsynth stream options table
		fifo_name="fun_bitsynth",
		lua=[=[


sounds={}

time=0 -- reset time this will be set to a realtime
sample_packet = function()

	local packet={}
	local ps={}

	-- remove finished sounds and generate new packets
	for nsound,sound in pairs(sounds) do
		if ( sound.total_length or 0 ) < sound.time then -- finished with
			sounds[nsound]=nil
		else
			ps[#ps+1]=sound.sample_packet() -- generate packet for each sound
		end
	end

	-- combine all packets
	for pi=1,packet_size do
		local a=0
		for i=1,#ps do
			a=a+(ps[i][pi]*0.5) -- half each sample and accumulate
		end
		packet[pi]=smooth_clip(a) -- smooth clip above 0.5 helps, not sure?
	end

	time=time+packet_size*sample_time

	return packet

end

sound = function(sound)

	if sound.stream_id then -- change this id

		local active=sounds[sound.stream_id]

		if active then

			if sound.stream=="release" then

				if active.sustain_off then
					active.sustain_off()
					sounds[active.stream_id]=nil
					sounds[active.ID]=active -- move so it can not be found again
				else -- force stop
					sounds[sound.stream_id] = nil
				end

				return active

			elseif sound.stream=="stop" then

				sounds[sound.stream_id] = nil

				return active

			elseif sound.stream=="play" then -- adjust old sound
			
				active.note=sound.note
				
				return active

			end

		else

			if sound.stream=="play" then -- new sound

				sounds[sound.stream_id]=sound
				sound.time=0
				
				return sound

			end

		end

	end
	
end

]=],
	}

	local qq=cake.sounds.queues[1]
	qq:stream_bitsynth(env)

	local memo = wire.memo({
		fifo=wire.fifo("bitstream"),
		data={
			action="stream",
			env=env,
		},
	}):send()

	return sfx
end

sfx.create=function(it,opts)
	it.opts=opts
	it.component="sfx"
	it.name=opts.name or it.component

	it.bitsynth=bitsynth

	it.render=function(...) -- render a bitsynth sound
		local memo = wire.memo({
			fifo=wire.fifo("bitrender"),
			data={
				action="render",
				envs={...}, -- bitsynth options table
			},
		}):send()
		local result=function()
--PRINT("memo",memo.result)
			if memo.result then
				if memo.result.fail then
					PRINT(memo.result.fail)
					return "" --fail
				end
				return memo.result.words
			end
		end
		return sounds.lazyload_wavtab( result, (...).name , bitsynth.frequency )
	end

	it.get=function(name)
		return assert(sounds.get(name))
	end

	it.play=function(name,pitch,gain) -- play a previously rendered sound, pitch and gain are scalars so default to 1
		local d=it.get(name)
		local op,og=d.pitch,d.gain
		d.pitch,d.gain=pitch or 1,gain or 1
		sounds.beep( d )
		d.pitch,d.gain=op,og
	end
	
	it.stream_sound=function(...)
		local memo = wire.memo({
			fifo=wire.fifo("bitstream"),
			data={
				action="sound",
				envs={...,{stream="play"}},
			},
		}):send()
	end
	
	it.update=function() -- nothing to do, maybe add a tracker later?
	end
	
	it.draw=function() -- nothing to do
	end

	return it
end


	return sfx
end
